// The setup guide's page, as OnboardingScreen.scaffold builds it: Android's header (a back circle, the seven-segment
// progress and "n/7", or Skip / Cancel on the path page), a scrolling body under a 26 sp heading (32 on Welcome and the
// last page), and a pinned footer with the 56 dp main button. The navigation bar is hidden on these pages: the header's
// back circle is setup's Back (SetupBack, which stops a connection that is trying first, as Android's back()). The
// numbers are VoltKit's SetupLayout, pinned to the Java there.

import SwiftUI
import VoltKit

struct SetupPage<Content: View, Bottom: View>: View {
    /// The page, for its header (none on Welcome and the last page).
    let page: SetupLayout.Page
    var title: String = ""
    var subtitle: String? = nil
    var big = false
    var centred = false
    /// A line the page brings into view when it arrives or changes (Motion.bringIntoView): the view marked
    /// `.id(SetupReveal.id)` holding it (the connect step's problem line, D24).
    var reveal: String? = nil
    @ViewBuilder let content: Content
    @ViewBuilder let bottom: Bottom
    /// The scrolling body's visible height, between the header and the footer.
    @State private var visibleHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let header = SetupLayout.hasHeader(page)
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !title.isEmpty { SetupHeading(text: title, big: big, centred: centred) }
                if let subtitle { SetupParagraph(text: subtitle, centred: centred) }
                content
            }
            .padding(.top, SetupLayout.contentTop(header: header))
            .padding(.bottom, SetupLayout.contentBottom)
            .setupColumn()
            .environment(\.setupVisibleHeight, visibleHeight)
        }
        // The least scroll that shows the whole line (scrollTo with no anchor), gliding with its arrival (CHANGE_MS).
        .onChange(of: reveal) { old, new in
            guard SetupReveal.bringsIntoView(old: old, new: new) else { return }
            DispatchQueue.main.async {
                VoltMotion.animate(reduce: reduceMotion, VoltReveal.change) { proxy.scrollTo(SetupReveal.id) }
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy -> CGFloat in
            proxy.size.height - proxy.safeAreaInsets.top - proxy.safeAreaInsets.bottom
        } action: { (height: CGFloat) in visibleHeight = height }
        .scrollDismissesKeyboard(.interactively)
        #if DEBUG
        // Renders only (-voltScroll bottom, and onboarding-style*: the last step's Home style choice): the page's end in sight.
        .defaultScrollAnchor(UserDefaults.standard.string(forKey: "voltScroll") == "bottom"
                             || RenderSetup.current?.screen.hasPrefix("onboarding-style") == true ? .bottom : nil)
        #endif
        .safeAreaInset(edge: .top, spacing: 0) {
            if header {
                SetupHeader(page: page)
                    .padding(.top, SetupLayout.pageTop)
                    .setupColumn()
                    .background(VoltPalette.background)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) { bottom }
                .padding(.top, SetupLayout.footerTop)
                .padding(.bottom, SetupLayout.pageBottom)
                .setupColumn()
                .background(VoltPalette.background.opacity(Bottom.self == EmptyView.self ? 0 : 1))
        }
        .background(VoltPalette.background.ignoresSafeArea())
        // Setup draws Android's own header (none on Welcome and the last page) instead of the bar.
        .toolbar(.hidden, for: .navigationBar)
        // iOS turns the edge swipe back off with the bar hidden: setup turns it back on where Back is a plain step back.
        .background(SetupSwipeBack(enabled: SetupSwipeBack.allowed(page)).frame(width: 0, height: 0))
        }
    }
}

/// The edge swipe back on setup pages. With the navigation bar hidden, iOS refuses the stack's pop gesture (checked with
/// a UI test, #756). While a setup page is on screen this hands the gesture a delegate that lets it begin whenever there
/// is a page to go back to, and gives the stack's own delegate back when the page goes. Not on the connect step (its
/// Back also ends the attempt: SetupBack.back) nor the last page (Android's Back there is Go to Home).
struct SetupSwipeBack: UIViewControllerRepresentable {
    let enabled: Bool
    /// Whether the page's Back takes a step of its own first (Search clears its query: HubSearchScreen.back). While it
    /// does, the swipe doesn't leave: a swipe that completes takes `step` instead, at its end, and one taken back does
    /// nothing (#1062 r1).
    var holds: (() -> Bool)? = nil
    var step: (() -> Void)? = nil

    static func allowed(_ page: SetupLayout.Page) -> Bool { page != .connect && page != .done }

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.enabled = enabled
        controller.holds = holds
        controller.step = step
    }

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        var enabled = true
        var holds: (() -> Bool)?
        var step: (() -> Void)?
        private weak var stackDelegate: UIGestureRecognizerDelegate?
        private weak var installedOn: UIGestureRecognizer?
        /// The edge swipe that takes the page's own step while it holds (the stack's pop is refused then).
        let stepSwipe = UIScreenEdgePanGestureRecognizer()

        /// Whether a swipe ending at `translation` (pt across) and `velocity` (pt/s) completes, as the stack's own pop
        /// does: past half the width, or flung onward.
        static func completes(translation: CGFloat, velocity: CGFloat, width: CGFloat) -> Bool {
            guard translation > 0 else { return false }
            return translation > width / 2 || velocity > 500
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let pop = navigationController?.interactivePopGestureRecognizer, installedOn == nil else { return }
            stackDelegate = pop.delegate
            installedOn = pop
            pop.delegate = self
            if step != nil, let host = navigationController?.view {
                stepSwipe.edges = .left
                stepSwipe.delegate = self
                stepSwipe.addTarget(self, action: #selector(stepSwiped(_:)))
                host.addGestureRecognizer(stepSwipe)
            }
        }

        @objc private func stepSwiped(_ swipe: UIScreenEdgePanGestureRecognizer) {
            guard swipe.state == .ended, let host = swipe.view else { return }
            stepEnded(translation: swipe.translation(in: host).x, velocity: swipe.velocity(in: host).x, width: host.bounds.width)
        }

        /// The step's swipe ended: a completed one takes the step if the page still holds.
        func stepEnded(translation: CGFloat, velocity: CGFloat, width: CGFloat) {
            guard Controller.completes(translation: translation, velocity: velocity, width: width), holds?() == true else { return }
            step?()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            restore()
        }

        deinit { MainActor.assumeIsolated { restore() } }

        private func restore() {
            stepSwipe.view?.removeGestureRecognizer(stepSwipe)
            guard let pop = installedOn else { return }
            if pop.delegate === self { pop.delegate = stackDelegate }
            installedOn = nil
        }

        /// The stack's pop begins where there is a page to go back to and the page doesn't hold; the step's swipe only
        /// where it does. Nothing is done as either begins.
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard enabled, (navigationController?.viewControllers.count ?? 0) > 1 else { return false }
            let held = holds?() == true
            return gestureRecognizer === stepSwipe ? held : !held
        }

        /// The step's swipe runs beside the page's own scrolling (the results list); the stack's pop keeps its rules.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            gestureRecognizer === stepSwipe
        }
    }
}

/// SetupPage's `reveal`: the line it brings into view.
enum SetupReveal {
    /// The id of the view holding the line.
    static let id = "setup-reveal"

    /// OnboardingScreen's problemShown (:2296-2300): a new line, or a different one, is brought into view; the same line
    /// shown again isn't, and none clears it so its next arrival is.
    static func bringsIntoView(old: String?, new: String?) -> Bool {
        guard let new, !new.isEmpty else { return false }
        return new != old
    }
}

extension SetupPage where Bottom == EmptyView {
    init(page: SetupLayout.Page, title: String = "", subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.page = page; self.title = title; self.subtitle = subtitle
        self.content = content(); self.bottom = EmptyView()
    }
}

private struct SetupVisibleHeightKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }

extension EnvironmentValues {
    /// The setup page's visible scrolling height (0 until measured): what a tall picture must fit to be seen whole.
    var setupVisibleHeight: CGFloat {
        get { self[SetupVisibleHeightKey.self] }
        set { self[SetupVisibleHeightKey.self] = newValue }
    }
}

extension View {
    /// scaffold's page: 20 dp at the sides, at most 560 dp wide, centred.
    func setupColumn() -> some View {
        padding(.horizontal, SetupLayout.pageSide)
            .frame(maxWidth: SetupLayout.maxWidth)
            .frame(maxWidth: .infinity)
    }
}

/// header(): the back circle, the progress, and the step counter or Skip / Cancel.
struct SetupHeader: View {
    let page: SetupLayout.Page
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var session = SetupSession.shared
    @State private var confirmingSkip = false

    var body: some View {
        let n = SetupLayout.number(page)
        HStack(spacing: 0) {
            Button { SetupBack.back(page, router: router, model: model, session: session) } label: {
                VoltLineIcon(key: "back", size: SetupLayout.backIcon)
                    .foregroundStyle(VoltPalette.text)
                    .frame(width: SetupLayout.backSide, height: SetupLayout.backSide)
                    .background(Circle().fill(VoltPalette.surface))
                    .contentShape(Circle())
            }
            .buttonStyle(.voltDisc)
            .accessibilityLabel(SetupText.back)
            .accessibilityIdentifier("setup-back")
            SetupProgress(current: n)
                .frame(height: SetupLayout.barHeight)
                .padding(.horizontal, SetupLayout.barGap)
            end(n)
                .frame(minWidth: SetupLayout.endMinWidth, minHeight: SetupLayout.backSide, alignment: .trailing)
        }
        .alert(SetupText.skipTitle, isPresented: $confirmingSkip) {
            Button(SetupText.skipKeepGoing, role: .cancel) {}
            Button(SetupText.skip) { SetupBack.finish(router: router, session: session) }
        } message: {
            Text(SetupText.skipMessage)
        }
    }

    @ViewBuilder private func end(_ n: Int) -> some View {
        switch SetupLayout.end(page, rerun: session.rerun) {
        case .skip, .cancel:
            let rerun = session.rerun
            Button {
                if rerun { SetupBack.leave(router: router, session: session) } else { confirmingSkip = true }
            } label: {
                Text(rerun ? SetupText.cancel : SetupText.skip)
                    .font(VoltTypeSpec(.regular, SetupLayout.linkText, .body).font)
                    .foregroundStyle(VoltPalette.muted)
                    .lineLimit(1)
                    .padding(.leading, 8).padding(.trailing, 4)
                    .frame(minHeight: SetupLayout.linkMinHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.voltRow)
            .accessibilityLabel(rerun ? SetupText.cancelAdding : SetupText.skipDescription)
            .accessibilityIdentifier("setup-skip")
        case .counter(let k):
            Text(SetupText.stepCounter(k))
                .font(VoltTypeSpec(.regular, SetupLayout.counterSize, .footnote).font)
                .foregroundStyle(VoltPalette.muted)
                .lineLimit(1)
                .accessibilityHidden(true)
        case .none:
            Color.clear.frame(width: 1, height: 1)
        }
    }
}

/// Progress: seven rounded segments, 5 dp tall and 4 apart; done ones in the accent, the current one half filled.
struct SetupProgress: View {
    let current: Int
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        Canvas { context, size in
            let w = CGFloat(SetupLayout.segmentWidth(Double(size.width))), h = CGFloat(SetupLayout.segmentHeight)
            let gap = CGFloat(SetupLayout.segmentGap), top = (size.height - h) / 2
            for (i, segment) in SetupLayout.segments(current: current).enumerated() {
                let bar = CGRect(x: CGFloat(i) * (w + gap), y: top, width: w, height: h)
                let shape = Path(roundedRect: bar, cornerRadius: h / 2)
                context.fill(shape, with: .color(segment == .full ? VoltPalette.accent : VoltPalette.raised))
                if segment == .half {
                    var half = context
                    half.clip(to: Path(CGRect(x: bar.minX, y: bar.minY, width: w / 2, height: h)))
                    half.fill(shape, with: .color(VoltPalette.accent))
                }
            }
        }
        // Canvas draws left to right; a right-to-left language mirrors it, as Android's rtl branch.
        .scaleEffect(x: direction == .rightToLeft ? -1 : 1, y: 1)
        .accessibilityElement()
        .accessibilityLabel(current > 0 ? SetupText.progressStep(current) : SetupText.progressChoose)
    }
}

/// heading(): 32 sp (big) or 26 sp bold, line spacing 1.02, a header for VoiceOver.
struct SetupHeading: View {
    let text: String
    var big = false
    var centred = false

    var body: some View {
        Text(text)
            .font(VoltTypeSpec(.bold, CGFloat(SetupLayout.headingSize(big: big)), big ? .largeTitle : .title).font)
            .foregroundStyle(VoltPalette.text)
            .multilineTextAlignment(centred ? .center : .leading)
            .frame(maxWidth: .infinity, alignment: centred ? .center : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// paragraph(): 14.5 sp muted, 3 dp extra line spacing, 12 dp above.
struct SetupParagraph: View {
    let text: String
    var centred = false

    var body: some View {
        Text(text)
            .font(VoltTypeSpec(.regular, CGFloat(SetupLayout.paragraphSize), .body).font)
            .lineSpacing(3)
            .foregroundStyle(VoltPalette.muted)
            .multilineTextAlignment(centred ? .center : .leading)
            .frame(maxWidth: .infinity, alignment: centred ? .center : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, SetupLayout.paragraphTop)
    }
}

/// fine(): 12 sp muted, 2 dp extra line spacing, 14 dp above.
struct SetupFine: View {
    let text: String
    var color: Color = VoltPalette.muted

    var body: some View {
        Text(text)
            .font(VoltTypeSpec(.regular, CGFloat(SetupLayout.fineSize), .footnote).font)
            .lineSpacing(2)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, SetupLayout.fineTop)
    }
}

/// link(): 14.5 sp in the accent, centred, 48 dp tall at least.
struct SetupLink: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(VoltTypeSpec(.regular, CGFloat(SetupLayout.linkText), .body).font)
                .foregroundStyle(VoltPalette.accentText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: SetupLayout.linkMinHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
    }
}

/// primary(): Ui.button at 16 sp, 56 dp tall at least.
struct SetupPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(VoltTypeSpec(.semibold, CGFloat(SetupLayout.primaryText), .headline).font)
            .multilineTextAlignment(.center)
            .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal)
            .padding(.vertical, VoltMetrics.buttonPaddingVertical)
            .frame(maxWidth: .infinity, minHeight: SetupLayout.primaryMinHeight)
            .foregroundStyle(enabled ? Color.white : VoltPalette.muted)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous)
                .fill(enabled ? VoltPalette.accent : VoltPalette.raised))
            .voltPress(configuration.isPressed, tint: VoltPress.primaryTint)
    }
}

/// Ui.secondaryButton: the raised fill with Android's outline; `icon` is Ui.decorate's 30 dp glyph, 12 dp before the
/// words; `minHeight` 48 unless the page asks for more (Back up Volt's 54).
struct SetupSecondaryButtonStyle: ButtonStyle {
    var icon: String? = nil
    var minHeight: CGFloat = VoltMetrics.buttonMinHeight
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            if let icon {
                VoltLineIcon(key: icon, size: 30 * 0.6).frame(width: 30, height: 30).foregroundStyle(VoltPalette.accent)
            }
            configuration.label
        }
            .font(VoltType.button.font)
            .multilineTextAlignment(.center)
            .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal)
            .padding(.vertical, VoltMetrics.buttonPaddingVertical)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .foregroundStyle(enabled ? VoltPalette.text : VoltPalette.muted)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous).fill(VoltPalette.raised))
            .overlay(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous).strokeBorder(VoltPalette.outline, lineWidth: 1))
            .voltPress(configuration.isPressed, tint: VoltPress.secondaryTint)
    }
}

/// Setup's Back (the header's circle) and its ways out, as OnboardingScreen.back() and finish().
enum SetupBack {
    /// back(): the connect step stops a connection that is still trying first (stopConnecting), then the page before.
    static func back(_ page: SetupLayout.Page, router: Router, model: AppModel, session: SetupSession) {
        if page == .connect { stopConnecting(model: model, session: session) }
        if router.path.isEmpty { return }
        router.path.removeLast()
    }

    /// stopConnecting(): ends an attempt that isn't ready (a ready link and a recording stay).
    static func stopConnecting(model: AppModel, session: SetupSession) {
        guard let id = session.scooterID, let c = model.connection, c.scooterID == id else { return }
        switch c.phase {
        case .ready, .stopped, .closed: return
        default: model.disconnect()
        }
    }

    /// Cancel (setup run again from My scooters or Settings): back to where it was opened, setup's progress dropped.
    static func leave(router: Router, session: SetupSession) {
        let back = session.returnPath
        session.endWithReport()
        router.path = back
    }

    /// finish(true) on first-run setup's Skip, and Go to Home: Home, setup's progress dropped.
    static func finish(router: Router, session: SetupSession) {
        session.endWithReport()
        router.path = []
    }
}
