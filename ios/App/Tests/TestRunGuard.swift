// The app suite's bundle-wide guard (VoltTests' NSPrincipalClass, project.yml): XCTest makes one when it loads the bundle,
// before any test runs.
//
// Volt must stay in front for the whole run. NotificationsTests' Allow tap once really opened iOS's Settings, which sent
// Volt to the background from test 651 (of 1534) to the end of every full run: from then on drawHierarchy drew SwiftUI's
// Canvas glyphs (and all of riding mode) blank, and Faster live readings (in front only) were off, so the riding classes
// passed in the full suite and failed on their own. So SubPageAway's opener (the pages' links to Settings) only records the
// link here, and if anything else sends Volt to the background, the test running then (or the next one) fails, naming
// the test it left during.

import UIKit
import XCTest
@testable import Volt

@objc(VoltTestRunGuard)
final class TestRunGuard: NSObject, XCTestObservation {
    /// The links SubPageAway was asked to open while no test had its own opener in place.
    @MainActor static var opened: [URL] = []
    /// The test running now (between its start and its end), and the last one that ended.
    private var running: XCTestCase?
    private var finished = "the first test"
    /// The test Volt left during (or just after): iOS takes a moment to switch apps.
    private var left: String?
    private var reported = false

    override init() {
        super.init()
        let install = { @MainActor in SubPageAway.shared.open = { TestRunGuard.opened.append($0) } }
        if Thread.isMainThread { MainActor.assumeIsolated(install) } else { DispatchQueue.main.sync { MainActor.assumeIsolated(install) } }
        NotificationCenter.default.addObserver(self, selector: #selector(wentToBackground),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTestObservationCenter.shared.addTestObserver(self)
    }

    // XCTest tells its observers, and UIKit posts this, on the main thread. A failure is recorded only while a test runs:
    // XCTest stops the process for one recorded after the test ended.
    @objc private func wentToBackground() {
        guard left == nil else { return }
        left = running?.name ?? finished
        if let running { report(running) }
    }

    func testCaseWillStart(_ testCase: XCTestCase) {
        running = testCase
        if left == nil, MainActor.assumeIsolated({ UIApplication.shared.applicationState == .background }) { left = finished }
        report(testCase)
    }

    func testCaseDidFinish(_ testCase: XCTestCase) {
        running = nil
        finished = testCase.name
    }

    private func report(_ testCase: XCTestCase) {
        guard !reported, let left else { return }
        reported = true
        testCase.record(XCTIssue(type: .assertionFailure, compactDescription:
            "Volt went to the background during or just after \(left): a test opened another app (UIApplication.open, "
            + "openURL). Every later render draws Canvas blank and in-front-only behaviour changes; stub the opener "
            + "(SubPageAway.open) instead."))
    }
}
