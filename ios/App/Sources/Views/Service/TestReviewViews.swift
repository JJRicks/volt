// Review of running and unfinished Experimental controls tries: the Scooter pages' banner (MainActivity's testBanner,
// MainActivity.java:3060-3066, 3495-3511) and the review cards (CompatibilityPanel.tests, java:143-243), shown on
// Service › Compatibility test and on its review-only route (the banner's and Experimental controls' Review). Drawn
// from TestReviewPage (VoltKit), which tests pin. The only write is Restore to / Set to: the try's journalled baseline,
// through the connection's session (Session.restoreTest: the try rule and GUIDED_RESTORE). Keep, Mark restored,
// Continue anyway and Dismiss record the owner's decision and write nothing.
import SwiftUI
import VoltKit

extension Route {
    /// Service › Compatibility test as the review only (Android's HubNav.Args.recovery()): Connect, the cards, nothing new.
    static let compatibilityReview = Route(HubPages.serviceCompatibility, item: "recovery")
}

@MainActor
enum TestReviewRoute {
    /// The banner's Review (MainActivity.java:3064): a running try opens Experimental controls, else the review.
    static func open(_ router: Router, experimental: Bool = false) {
        let page = experimental ? HubPages.serviceExperimental : HubPages.serviceCompatibility
        var path = HubPages.path(page).dropFirst().filter { AreaRegistry.shared.hasPage($0) }.map { Route($0) }
        if !experimental, !path.isEmpty { path[path.count - 1] = .compatibilityReview }
        router.path = path
    }
}

extension AppModel {
    /// The connection's session when it is a real scooter's (a simulation reviews nothing against a scooter).
    private var reviewSession: Session? {
        guard let c = connection, !c.isSimulated, c.phase != .closed else { return nil }
        return c.session
    }

    /// What the banner and the cards read (BleController with its active profile): the active saved scooter, every saved
    /// scooter, and the live session when it is that scooter's. While a simulation runs, the simulation's own scope:
    /// no saved scooter's record shows or can be resolved there (#897 r1).
    func testReviewInputs() -> TestReviewPage.Inputs {
        let simulating = connection.map { $0.isSimulated && $0.phase != .closed } ?? false
        return TestReviewPage.Inputs(journal: testJournal, profileId: activeScooter?.id.uuidString,
                                     savedProfiles: Set(saved.map(\.id.uuidString)), session: reviewSession, simulating: simulating)
    }

    /// Launch (ScooterService.java:259, BleController.recoverTests): every unfinished try still mid-step becomes
    /// outstanding for review. Nothing is written.
    func recoverTests() {
        GuidedTest.recover(testJournal, wallMs: RideController.wallMs())
    }

    /// One review card's action. Restore goes through the session (the journalled baseline, the try rule, GUIDED_RESTORE)
    /// after the recording flag is brought up to date; the rest write nothing. Returns the words to show when it refused.
    @discardableResult
    func reviewAction(_ kind: TestReviewPage.ActionKind, _ testId: String) -> String? {
        let inputs = testReviewInputs(), wall = RideController.wallMs()
        // A simulation shows no saved scooter's card, so nothing here may act on one.
        if inputs.simulating { return nil }
        let c = connection
        c?.securityMessage = nil
        if inputs.session != nil { c?.syncRecording() }
        var refused: String?
        switch kind {
        case .restore:
            if let s = inputs.session {
                if !s.restoreTest(testId, wallMs: wall) { refused = c?.securityMessage }
            } else { refused = TextCatalog.string("ble_connect_first") }
        case .keep: if !TestReviewPage.decline(inputs, testId, kept: true, wallMs: wall) { refused = c?.securityMessage ?? TextCatalog.string("ble_test_records_unavailable") }
        case .dismiss: if !TestReviewPage.decline(inputs, testId, kept: false, wallMs: wall) { refused = c?.securityMessage ?? TextCatalog.string("ble_test_records_unavailable") }
        case .markRestored: if inputs.session?.markTestRestored(testId, wallMs: wall) != true { refused = c?.securityMessage }
        case .continueAnyway: inputs.session?.confirmTestFirmware(testId)
        case .cancel: inputs.session?.cancelTest()
        case .yes: c?.testEffect(true)
        case .no: c?.testEffect(false)
        case .skip: c?.testEffect(nil)
        case .close: inputs.session?.closeTest()
        }
        c?.publishControls()
        objectWillChange.send()
        return refused
    }
}

// MARK: the banner

/// The Scooter pages' banner for an unfinished or running try (MainActivity's testBanner): its words and the Review pill.
struct TestReviewBannerHost: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        if let c = model.connection { Watching(connection: c) } else { TestReviewBannerView(banner: TestReviewPage.banner(model.testReviewInputs())) }
    }
    private struct Watching: View {
        @ObservedObject var connection: ScooterConnection
        @EnvironmentObject private var model: AppModel
        var body: some View { TestReviewBannerView(banner: TestReviewPage.banner(model.testReviewInputs())) }
    }
}

/// testBanner: the lab icon, the words, and Review (MainActivity.java:3060-3064): the accent tint and outline, 16 dp
/// corners, 52 dp tall at least, the pill beside the words or under them at the largest text sizes.
struct TestReviewBannerView: View {
    let banner: TestReviewPage.Banner?
    @EnvironmentObject private var router: Router
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let banner {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                      : AnyLayout(HStackLayout(spacing: 10))
            layout {
                HStack(spacing: 10) {
                    Image(systemName: "flask").voltSymbol(16).foregroundStyle(VoltPalette.text).accessibilityHidden(true)
                    Text(banner.text).font(VoltType.caption.font).foregroundStyle(VoltPalette.text)
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("scooter-test-banner")
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                Button { TestReviewRoute.open(router, experimental: banner.opensExperimental) } label: {
                    Text(TextCatalog.string("main_controls_review"))
                        .font(VoltType.pill.font)
                        .foregroundStyle(VoltPalette.accentText)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(VoltPalette.accent.opacity(0.14)))
                }
                .buttonStyle(.voltPill)
                .accessibilityLabel(banner.spoken)
                .accessibilityIdentifier("scooter-review-test")
            }
            .padding(.horizontal, 14).padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VoltPalette.accent.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(VoltPalette.accent.opacity(0.35), lineWidth: 1))
        }
    }
}

// MARK: the cards

/// CompatibilityPanel.tests: the running try's card, each unfinished one, removed scooters', and the notes.
struct TestReviewSection: View {
    let recovery: Bool
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @State private var refusal: String?

    var body: some View {
        let inputs = model.testReviewInputs()
        let parked = inputs.session?.testParked ?? false
        let screen = TestReviewPage.screen(inputs, recovery: recovery, parked: parked)
        if screen.connect {
            Button(TextCatalog.string("compat_connect")) { LastSeenBannerHost.connect(model, router) }
                .buttonStyle(VoltPrimaryButtonStyle()).accessibilityIdentifier("compat-review-connect")
        }
        ForEach(screen.cards) { card in TestReviewCardView(card: card, act: act, parked: parkedBinding(inputs.session)) }
        if let refusal { note(refusal).accessibilityIdentifier("compat-review-refusal") }
        ForEach(screen.notes, id: \.self) { note($0) }
    }

    private func act(_ kind: TestReviewPage.ActionKind, _ testId: String) {
        refusal = model.reviewAction(kind, testId)
    }

    private func parkedBinding(_ session: Session?) -> Binding<Bool> {
        Binding(get: { session?.testParked ?? false }, set: { session?.testParked = $0; model.objectWillChange.send() })
    }

    private func note(_ text: String) -> some View {
        Text(text).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4).accessibilityIdentifier("compat-note")
    }
}

/// One card (CompatibilityPanel.liveTest / unfinished / orphaned).
struct TestReviewCardView: View {
    let card: TestReviewPage.Card
    let act: (TestReviewPage.ActionKind, String) -> Void
    let parked: Binding<Bool>

    var body: some View {
        VoltCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(card.title).font(VoltType.rowTitle.font.weight(.bold)).foregroundStyle(VoltPalette.text).accessibilityAddTraits(.isHeader)
                ForEach(card.lines, id: \.label) { line in
                    Text(L.compatIdentityLine(line.label, line.value)).font(VoltType.cardCaption.font).foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let outcomes = card.outcomes { muted(outcomes) }
                if let question = card.question {
                    Text(question).font(VoltType.body.font).foregroundStyle(VoltPalette.text).fixedSize(horizontal: false, vertical: true)
                }
                if let message = card.message {
                    let text = Text(message).font(card.kind == .live ? VoltType.caption.font : VoltType.body.font)
                        .foregroundStyle(card.kind == .live ? VoltPalette.muted : VoltPalette.text).fixedSize(horizontal: false, vertical: true)
                    if card.live { text.accessibilityAddTraits(.updatesFrequently) } else { text }
                }
                if let restoration = card.restoration {
                    Text(restoration).font(VoltType.caption.font.weight(.bold))
                        .foregroundStyle(card.restorationOK ? VoltPalette.ok : VoltPalette.text).padding(.top, 6)
                }
                if card.parked != nil {
                    Toggle(isOn: parked) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(TextCatalog.string("compat_parked")).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                            muted(TextCatalog.string("compat_parked_no_motion"))
                        }
                    }
                    .tint(VoltPalette.accent).accessibilityIdentifier("compat-review-parked")
                }
                if let reason = card.reason { muted(reason) }
                ForEach(Array(card.actions.enumerated()), id: \.offset) { _, action in
                    let button = Button(action.title) { act(action.kind, card.testId) }.disabled(!action.enabled)
                        .accessibilityIdentifier("compat-review-\(action.kind.rawValue)")
                    Group {
                        if action.primary { button.buttonStyle(VoltPrimaryButtonStyle()) } else { button.buttonStyle(VoltSecondaryButtonStyle()) }
                    }
                    .accessibilityLabel(action.spoken ?? action.title)
                    .padding(.top, 4)
                }
            }
        }
        .accessibilityIdentifier("compat-review-card")
    }

    private func muted(_ text: String) -> some View {
        Text(text).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
    }
}
