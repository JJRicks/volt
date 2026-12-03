// Export ride data (RidesScreen.exportSheet, showExportSheet, saveSingle, saveSeveral, RideExportFolderActivity): what a
// ride offers, the remembered choice, and the files written off the main thread into a staging folder of their own.
// One file goes to iOS's share sheet; several go to a folder the rider picks, copied in with " (1)" rather than over
// a file of the same name. The staging folder is removed on every path: saved, cancelled, failed, or at the next
// launch for a run that was ended.

import Foundation
import VoltKit

extension RideController {
    /// Android's phone journals' folder (ScooterService: files/phone-rides); a ride restored with one keeps it here.
    var phoneDirectory: URL { root.appendingPathComponent("phone-rides", isDirectory: true) }
    /// Where exports are staged: the app's caches, its own folder.
    static var exportCache: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("ride-exports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// What the sheet needs: the analysis, the phone recording as it is now, where the files are, and the files' stem.
    struct ExportRide: Identifiable {
        let id: String
        let summary: RideStore.Summary
        let phone: RideExportFiles.Phone?
        let sources: RideExportFiles.Sources
        let stem: String
    }

    /// RidesScreen.exportSheet's reads, off the main thread: nil (RidesScreen's "recording unavailable") without an analysis.
    func exportRide(_ id: String, zone: TimeZone = .current, done: @escaping (ExportRide?) -> Void) {
        let phoneDir = phoneDirectory
        let recorder = phone
        // The analysis and the journal's place from the library on the rides queue (quick); the phone recording, which
        // can be long, on the export queue (Android's chartLoader), so a stop's queue.sync never waits behind it.
        queue.async { [self] in
            // A phone recorder still finishing this ride writes its last batch first.
            recorder?.drain()
            let summary = (try? library?.get(id)) ?? nil
            let journal = try? library?.journal(id)
            RideController.exportQueue.async {
                RideController.readExport(id, zone: zone, summary: summary, journal: journal, phoneDir: phoneDir, done: done)
            }
        }
    }

    private static func readExport(_ id: String, zone: TimeZone, summary: RideStore.Summary?, journal: URL?, phoneDir: URL,
                                   done: @escaping (ExportRide?) -> Void) {
        do {
            let raw = phoneDir.appendingPathComponent(id + "-phone.csv"), motion = phoneDir.appendingPathComponent(id + "-motion.csv")
            let hasRaw = RideController.isFile(raw), hasMotion = RideController.isFile(motion)
            var phone: RideExportFiles.Phone?
            if FileManager.default.fileExists(atPath: phoneDir.path) {
                var track: PhoneTrack?, unreadable = false
                // A stopped ride's phone journal is complete once the recorder's queue has drained (above).
                if hasRaw || hasMotion {
                    do { track = try PhoneTrack.load(id: id, raw: raw) } catch { unreadable = true }
                }
                phone = RideExportFiles.Phone(saving: false, journal: hasRaw, motion: hasMotion, track: track, unreadable: unreadable)
            }
            let ride = summary.map {
                ExportRide(id: id, summary: $0, phone: phone,
                           sources: RideExportFiles.Sources(journal: journal, phoneRaw: hasRaw ? raw : nil, motion: hasMotion ? motion : nil),
                           stem: RideExportFiles.stem(id, $0, zone: zone))
            }
            DispatchQueue.main.async { done(ride) }
        }
    }

    /// The remembered choice (ride_export_choice).
    var exportChoice: Set<RideExportFiles.Format> { RideExportFiles.parse(settings.string(forKey: RideExportFiles.choiceKey)) }
    /// Remembers the boxes as they were for each format offered, the earlier choice for the rest.
    func rememberExport(_ checked: Set<RideExportFiles.Format>, for ride: ExportRide) {
        let next = RideExportFiles.remember(exportChoice, ride.phone, checked)
        settings.set(RideExportFiles.format(next), forKey: RideExportFiles.choiceKey)
    }

    /// The files of one export, written: the staging folder (removed by whoever takes it) and each file in it, in order.
    struct ExportFiles {
        let staging: URL
        let files: [(RideExportFiles.Format, URL)]
    }
    enum ExportFailure: Error { case missing, failed, cancelled }

    /// Writes the chosen formats into a new staging folder off the main thread (and off the recording's queue). A
    /// failure, or `job` cancelled (the page left), removes the folder and nothing reaches a share sheet or folder.
    func writeExport(_ ride: ExportRide, _ formats: [RideExportFiles.Format], cache: URL = RideController.exportCache,
                     job: ExportJob = ExportJob(), done: @escaping (Result<ExportFiles, ExportFailure>) -> Void) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let now = wallClock()
        let track = ride.phone?.track
        RideController.exportQueue.async {
            var staging: URL?
            let result: Result<ExportFiles, ExportFailure>
            do {
                let dir = try RideExportFiles.newStaging(cache, now: now)
                staging = dir
                var files: [(RideExportFiles.Format, URL)] = []
                for format in formats {
                    if job.cancelled { throw ExportFailure.cancelled }
                    let url = dir.appendingPathComponent(RideExportFiles.fileName(format, ride.stem))
                    try RideExportFiles.write(format, rideId: ride.id, summary: ride.summary, sources: ride.sources, track: track,
                                              appVersion: version, to: url, cancelled: { job.cancelled })
                    files.append((format, url))
                }
                if job.cancelled { throw ExportFailure.cancelled }
                result = .success(ExportFiles(staging: dir, files: files))
            } catch is RideExportFiles.Missing {
                RideExportFiles.remove(staging); result = .failure(.missing)
            } catch ExportFailure.cancelled {
                RideExportFiles.remove(staging); result = .failure(.cancelled)
            } catch {
                RideExportFiles.remove(staging); result = .failure(job.cancelled ? .cancelled : .failed)
            }
            DispatchQueue.main.async {
                // The page went while it was written: the files never reach a share sheet or a folder.
                if case let .success(made) = result, job.cancelled { RideExportFiles.remove(made.staging); done(.failure(.cancelled)); return }
                done(result)
            }
        }
    }

    /// Copies each staged file into the folder the rider picked (security-scoped while writing), " (1)" and on rather
    /// than over a file of the same name, then removes the staging folder. Returns how many were saved.
    /// `save` off the main thread (a long ride's files are large); `done` on the main thread with how many were saved.
    func saveExport(_ made: ExportFiles, to folder: URL, done: @escaping (Int) -> Void) {
        RideController.exportQueue.async {
            let saved = RideController.save(made, to: folder)
            DispatchQueue.main.async { done(saved) }
        }
    }

    static func save(_ made: ExportFiles, to folder: URL) -> Int {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() }; RideExportFiles.remove(made.staging) }
        var saved = 0
        for (_, file) in made.files {
            let target = available(folder, file.lastPathComponent)
            do { try FileManager.default.copyItem(at: file, to: target); saved += 1 } catch { }
        }
        return saved
    }

    /// The name in `folder`, or with " (1)", " (2)" … before its ending when taken (Android's document provider's rule).
    static func available(_ folder: URL, _ name: String) -> URL {
        var url = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return url }
        let dot = name.lastIndex(of: ".")
        let base = dot.map { String(name[..<$0]) } ?? name, ending = dot.map { String(name[$0...]) } ?? ""
        var n = 1
        repeat {
            url = folder.appendingPathComponent(base + " (" + String(n) + ")" + ending); n += 1
        } while FileManager.default.fileExists(atPath: url.path)
        return url
    }

    static let exportQueue = DispatchQueue(label: "volt.ride-export", qos: .userInitiated)

    /// At launch nothing is being saved: any staging folder left is from a run that was ended.
    static func removeLeftoverExports() {
        RideExportFiles.removeStale(exportCache, now: RideController.wallMs(), all: true)
    }

    private static func isFile(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && !directory.boolValue
    }
}

/// One export in progress; `cancel()` when its page goes (the files are then removed, never handed on).
final class ExportJob {
    private let lock = NSLock()
    private var stopped = false
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    func cancel() { lock.lock(); stopped = true; lock.unlock() }
}
