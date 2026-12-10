// Sub-pages close after a minute away (Android's MainActivity.onPause markAway, resume's expireAway, HubNav's rule):
// Volt leaving the screen over a sub-page starts a clock; back on screen a minute or more later, the open sub-pages close
// back to their subject (Home and a subject's own page are kept). A restart opens Home: the iPhone keeps no page stack
// across launches, which is Android's fresh start (clearAway, a new HubNav).
//
// The iPhone's counterparts of Android's exceptions:
// - setup (Android's OnboardingScreen fills the window): the setup pages and Add a scooter, which is setup's flow here;
// - Volt's own dialogs and sheets (OwnDialogs): anything Volt presents over its window (sheets, confirmations, share and
//   file pickers), the areas' root sheets, and a ride's details, which Android shows as a dialog over All rides;
// - a page that sent the owner to another app (launchedAt): opened(_:) marks it, as startActivity does.
// The clock is the device's monotonic one, which keeps counting while the phone sleeps. Android also stores the boot
// count, since its clock survives the process; here the clock lives with the process, which can't outlive a boot.

import SwiftUI
import VoltKit

@MainActor
final class SubPageAway {
    static let shared = SubPageAway()

    /// Milliseconds on a clock that keeps counting while the phone sleeps (Android's elapsedRealtime).
    var now: () -> Int64 = { Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1_000_000) }
    /// Whether Volt presents anything over its window now (OwnDialogs.showing).
    var presenting: @MainActor () -> Bool = { SubPageAway.windowPresents() }
    /// Hands the link to iOS (another app comes in front). The app's tests replace it (TestRunGuard): a test that really
    /// opened Settings left Volt in the background for the rest of the run.
    var open: @MainActor (URL) -> Void = { UIApplication.shared.open($0) }
    /// When Volt left over a sub-page it may close (nil: it didn't, or the return already read it).
    private(set) var awayAt: Int64?
    /// When a page last sent the owner to another app (-1: none since the last leave).
    private(set) var launchedAt: Int64 = -1

    /// A deliberate route (a notice's tap) beats an expired return: the away clock stops (MainActivity.clearAway).
    func clearAway() { awayAt = nil }

    /// A page opens another app (Settings, a link): leaving just after keeps its page for the return.
    func opened(_ url: URL) {
        launchedAt = now()
        open(url)
    }

    /// The scene's phase changed: leaving the screen may start the clock; coming back closes expired sub-pages.
    func phaseChanged(from old: ScenePhase, to phase: ScenePhase, router: Router) {
        if old == .active && phase != .active { left(router) }
        if phase == .active && old != .active, let kept = returned(router.path) {
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { router.path = kept }
        }
    }

    private func left(_ router: Router) {
        let at = now()
        let path = router.path
        let ownDialog = presenting() || !router.sheets.isEmpty || SubPageAway.dialogPages.contains(path.last?.page ?? "")
        // The first leave since Volt was last on screen sets the clock (markAway).
        if awayAt == nil && HubNav.awayClockStarts(subPagesOpen: HubNav.subPagesOpen(SubPageAway.stack(path)),
                                                   setupShowing: SubPageAway.setupShowing(path),
                                                   ownDialogShowing: ownDialog, launchedAt: launchedAt, now: at) {
            awayAt = at
        }
        launchedAt = -1
    }

    /// expireAway: the stack to show after an expired stay away, or nil to keep it. The clock stops either way.
    private func returned(_ path: [Route]) -> [Route]? {
        guard let away = awayAt else { return nil }
        awayAt = nil
        guard HubNav.awayExpired(awayAt: away, awayBoot: 0, now: now(), boot: 0),
              let kept = HubNav.closeSubPages(SubPageAway.stack(path)) else { return nil }
        return kept.dropFirst().filter { AreaRegistry.shared.hasPage($0) }.map { Route($0) }
    }

    /// The iPhone's pages for what Android shows as a dialog over its page (OwnDialogs): a ride's details, and Charge
    /// history's recordings list and a recording's details (ChargeHistoryDialog).
    static let dialogPages: Set<String> = [Route.rideDetailPage, Route.chargeRecordingsPage, Route.chargeRecordingPage]

    /// The router's stack as Android's HubNav holds it: Home, then each page's HubPages id.
    static func stack(_ path: [Route]) -> [String] { [HubPages.home] + path.map { HubNav.hubPage($0.page) } }

    /// Setup fills the window: first-run setup and Add a scooter (Route.setup, Route.add).
    static func setupShowing(_ path: [Route]) -> Bool {
        path.contains { $0.page.hasPrefix("setup.") || $0.page.hasPrefix(Route.add.page) }
    }

    private static func windowPresents() -> Bool {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .contains { $0.rootViewController?.presentedViewController != nil }
    }

    #if DEBUG
    func resetForTests() { awayAt = nil; launchedAt = -1 }
    #endif
}
