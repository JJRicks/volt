// Ported from Volt's src/com/jjricks/volt/HubNav.java: the rule that closes open sub-pages after a long time away
// (closeSubPages, subPagesOpen, RETENTION_MS, awayExpired, LAUNCH_GRACE_MS, awayClockStarts). Android keeps its page
// stack as HubPages ids from Home up; here a stack is the same: "home" first, then each page shown above it.
// Cases: tests/HubNavTest.java's retention() and awayClock(), in HubNavTests.swift.

import Foundation

public enum HubNav {
    /// How long Volt may stay in the background before its open sub-pages close (generalizes More's old minute).
    public static let retentionMs: Int64 = 60_000
    /// How soon after Volt itself opened another app (an email, a file picker) leaving still counts as that app's.
    public static let launchGraceMs: Int64 = 2_000

    /// Whether the stack holds pages that closeSubPages would close: anything above the shown page's subject (a
    /// sub-page, or pages opened through other subjects). False at Home and on a subject's, Settings' or Search's own page.
    public static func subPagesOpen(_ stack: [String]) -> Bool {
        HubPages.path(HubPages.subjectOf(stack.last)) != stack
    }

    /// After a long time away (retentionMs, see awayExpired): sub-pages close back to their subject, which stays open;
    /// Home and a subject's own page are kept. The stack to show, or nil when nothing changes.
    public static func closeSubPages(_ stack: [String]) -> [String]? {
        guard subPagesOpen(stack) else { return nil }
        return HubPages.path(HubPages.subjectOf(stack.last))
    }

    /// Whether a stay away from the app has expired its sub-pages: awayAt is the clock when Volt left (negative when it
    /// never did), awayBoot and boot the device's boot then and now. A clock that went backwards or another boot always
    /// expires; a short return (a permission dialog, a quick app switch) keeps them.
    public static func awayExpired(awayAt: Int64, awayBoot: Int, now: Int64, boot: Int) -> Bool {
        if awayAt < 0 { return false }
        return now < awayAt || now - awayAt >= retentionMs || awayBoot != boot
    }

    /// Whether leaving starts the away clock that closes sub-pages after retentionMs. Only when there is something for
    /// it to close (subPagesOpen for the stack being left); not while setup fills the window; not while one of Volt's
    /// own dialogs or sheets is showing (an editor may hold unsaved text); not when a page itself sent the owner to
    /// another app just before (launchedAt: when Volt last opened one, negative for none). A clock that went backwards
    /// does not count as a launch.
    public static func awayClockStarts(subPagesOpen: Bool, setupShowing: Bool, ownDialogShowing: Bool,
                                       launchedAt: Int64, now: Int64) -> Bool {
        if !subPagesOpen || setupShowing { return false }
        let launched = launchedAt >= 0 && now >= launchedAt && now - launchedAt <= launchGraceMs
        return !ownDialogShowing && !launched
    }

    /// The HubPages page an iPhone page id belongs to: itself when known, else the nearest known id it extends
    /// ("ride.rides.detail" → "ride.rides", "settings.scooters.add.key" → "settings.scooters"); Home for none.
    public static func hubPage(_ id: String) -> String {
        var at = id
        while !HubPages.known(at) {
            guard let dot = at.lastIndex(of: ".") else { return HubPages.home }
            at = String(at[..<dot])
        }
        return at
    }
}
