// Ride details' Scooter warning codes read (RidesScreen.WarningSection, Android #992). A summary from the saved index
// keeps no codes (its layout is shared with Android), so details reads them: the journal's place on the rides queue
// (quick), its replay on the codes' own low-priority queue (Android's warningLoader: never the rides queue the recorder
// uses, never the chart queue, so Expand's full chart never waits behind it), then the replay kept on the rides queue,
// so reopening the ride reads nothing again. The read runs only while the section is on screen: leaving the ride, the
// app going to the background or a page opening over it cancels it, and a generation drops a cancelled read's late
// result (#992 round 1, F05).

import Foundation
import VoltKit

extension RideController {
    /// The codes' own queue (RidesScreen.warningLoader, Thread.MIN_PRIORITY): below the chart queue's userInitiated.
    static let warningQueue = DispatchQueue(label: "volt.ride-warning-codes", qos: .utility)

    /// RideStore.withWarningCodes: the ride's summary with its warning codes known (nil when it can't be read), on the
    /// main thread. Cancelled, it stops between the steps and answers nothing; a replay already running finishes and is
    /// kept for the next visit.
    func loadWarningCodes(_ id: String, done: @escaping (RideStore.Summary?) -> Void) -> TrendLoad {
        let load = TrendLoad()
        queue.async { [self] in
            guard !load.cancelled else { return }
            let source: RideLibrary.WarningCodesSource?
            do { source = try library?.warningCodesSource(id) } catch { source = nil }
            guard case .replay(let url, let length, let modified, let fallback)? = source else {
                var summary: RideStore.Summary?
                if case .ready(let ready)? = source { summary = ready }
                DispatchQueue.main.async { if !load.cancelled { done(summary) } }
                return
            }
            RideController.warningQueue.async { [self] in
                guard !load.cancelled else { return }
                // A read started again while a cancelled one's replay still ran found no kept replay then, and queued
                // behind it: that replay is kept by now (its keep reached the rides queue before this block ran), so the
                // cache is looked at again and the journal never replays twice (#1007 r1).
                let again: RideLibrary.WarningCodesSource? = queue.sync { try? library?.warningCodesSource(id) }
                if case .ready(let ready)? = again {
                    DispatchQueue.main.async { if !load.cancelled { done(ready) } }
                    return
                }
                beforeWarningRead?()
                let parsed = try? RideLibrary.replayTrend(url, id: id)
                queue.async { [self] in
                    // Kept even when cancelled meanwhile, as Android's replay caches itself: the next visit reads nothing.
                    var summary: RideStore.Summary? = fallback
                    if let parsed { summary = library?.keepReplayedSummary(id, length: length, modified: modified, parsed) ?? fallback }
                    DispatchQueue.main.async { if !load.cancelled { done(summary) } }
                }
            }
        }
        return load
    }
}

/// The section's codes and its read (WarningSection.load / cancel): one per ride details page. Main thread only.
final class RideWarningReader: ObservableObject {
    struct Known: Equatable {
        let codes: [RideStore.WarningCode]
        let omitted: Int64
    }
    /// The codes once known (from the summary, or the read); empty for a ride without any or an unreadable journal.
    @Published private(set) var known: Known?
    private var load: RideController.TrendLoad?
    /// Bumped by every start and cancel: an answer from an older read is dropped.
    private var generation = 0
    /// Tests: how many reads were started.
    private(set) var started = 0
    var reading: Bool { load != nil }

    /// The ride's summary arrived: codes it knows (a replay's, the recording's) are shown as they are, and nothing is read.
    func summary(_ s: RideStore.Summary) {
        guard known == nil, let codes = s.warningCodes else { return }
        known = Known(codes: codes, omitted: s.warningCodesOmitted)
        cancel()
    }

    /// Starts or cancels the read to match: codes not known yet, and the section on screen (shown, the app not in the
    /// background, no page over it).
    func update(id: String, rides: RideController, onScreen: Bool) {
        if known != nil || !onScreen { cancel(); return }
        if load != nil { return }
        generation += 1
        let current = generation
        started += 1
        load = rides.loadWarningCodes(id) { [weak self] summary in
            guard let self, current == self.generation else { return }
            self.load = nil
            // An unreadable journal shows nothing, as a ride without codes does.
            if let summary, let codes = summary.warningCodes { self.known = Known(codes: codes, omitted: summary.warningCodesOmitted) }
            else { self.known = Known(codes: [], omitted: 0) }
        }
    }

    func cancel() {
        generation += 1
        load?.cancel()
        load = nil
    }
}
