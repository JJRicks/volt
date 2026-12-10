// Widgets Home's edit-mode motion, as Android's DashboardScreen draws it (parity A5-A10): the staggered way into and out
// of editing (EditTransition), the cards' jiggle (Grid.jiggleFrame), the lifted card (Grid.beginGesture/finishGesture),
// the grid's reflow timings, the new card's reveal (WidgetReveal) and the removal ghost (WidgetRemovalEffect). The
// numbers and curves live here as pure rules, proven by WidgetsEditMotionTests; the views only read them. With Reduce
// Motion every one of them is an instant change (Android's Ui.motionEnabled false).

import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import VoltKit

enum WidgetsEditMotion {
    // MARK: entering and leaving (EditTransition)

    /// The cards' content while editing (EDIT_DIM).
    static let dim = 0.4
    /// Entering: each card's content dims over 240 ms, its handles pop from 85% over 200 ms; leaving: the content
    /// brightens over 180 ms after a 70 ms lead while the handles fade over 160 ms. The grid glides over 210 ms.
    static let enterContentMs = 240, leaveContentMs = 180, leaveLeadMs = 70, popMs = 200, leaveHandlesMs = 160, glideMs = 210
    static let popScale: CGFloat = 0.85

    /// The delay between cards on the way in: at most 20 ms, the whole stagger within 350 ms less the content's fade
    /// (Java's long division); none on the way out or for one card.
    static func stagger(count: Int, leaving: Bool) -> Int {
        leaving || count < 2 ? 0 : min(20, (350 - enterContentMs) / (count - 1))
    }

    /// The transition's length: its last card's fade, at least the grid's glide.
    static func duration(count: Int, leaving: Bool) -> Int {
        let content = leaving ? leaveContentMs : enterContentMs, lead = leaving ? leaveLeadMs : 0
        return max(glideMs, lead + content + stagger(count: count, leaving: leaving) * max(0, count - 1))
    }

    /// The cards in the transition's order: by their top, then their left (EditTransition's sort over the laid-out tiles).
    static func order(_ cells: [DashboardLayout.Cell]) -> [String] {
        cells.sorted { $0.y != $1.y ? $0.y < $1.y : $0.x < $1.x }.map(\.id)
    }

    /// When a card's content starts to fade: its place times the stagger on the way in, the 70 ms lead on the way out.
    static func contentDelayMs(index: Int, count: Int, leaving: Bool) -> Int {
        leaving ? leaveLeadMs : stagger(count: count, leaving: false) * index
    }

    /// Motion.STANDARD over `ms`.
    static func standard(_ ms: Int, delayMs: Int = 0) -> Animation {
        let curve = Animation.timingCurve(0.2, 0, 0, 1, duration: Double(ms) / 1000)
        return delayMs > 0 ? curve.delay(Double(delayMs) / 1000) : curve
    }

    /// A card's content fade into or out of editing.
    static func contentAnimation(index: Int, count: Int, leaving: Bool) -> Animation {
        standard(leaving ? leaveContentMs : enterContentMs, delayMs: contentDelayMs(index: index, count: count, leaving: leaving))
    }

    /// How an editing control comes and goes (EditTransition): it pops in from 85% over 200 ms STANDARD after `delayMs`,
    /// and goes as a fading picture over 160 ms (the exit ghosts' PathInterpolator(.4, 0, 1, 1)), taking no touch from
    /// the moment it starts to go. None with Reduce Motion.
    static func handleTransition(delayMs: Int, reduce: Bool) -> AnyTransition {
        if reduce { return .identity }
        let pop = AnyTransition.scale(scale: popScale).combined(with: .opacity).animation(standard(popMs, delayMs: delayMs))
        let fade = AnyTransition.opacity.combined(with: .modifier(active: Departing(gone: true), identity: Departing(gone: false)))
            .animation(.timingCurve(0.4, 0, 1, 1, duration: Double(leaveHandlesMs) / 1000))
        return .asymmetric(insertion: pop, removal: fade)
    }

    // MARK: the jiggle (Grid.jiggleFrame)

    /// ±0.2° on a 620 ms sine, each card at its own phase, ramping in over 160 ms.
    static let jiggleDegrees = 0.2, jiggleHalfPeriodMs = 310.0, jiggleRampMs = 160.0

    /// A card's angle (degrees) `elapsedMs` after the jiggle started.
    static func jiggleAngle(elapsedMs: Double, id: String) -> Double {
        let ramp = min(1, max(0, elapsedMs) / jiggleRampMs)
        let phase = Double(javaHash(id) & 255) * Double.pi / 128
        return jiggleDegrees * ramp * sin(max(0, elapsedMs) * Double.pi / jiggleHalfPeriodMs + phase)
    }

    /// Java's String.hashCode over UTF-16 units.
    static func javaHash(_ text: String) -> Int32 {
        var h: Int32 = 0
        for unit in text.utf16 { h = h &* 31 &+ Int32(unit) }
        return h
    }

    // MARK: the lifted card and the grid's reflow (Grid)

    /// A card taken to move or resize: drawn at 94%, its content shown in full over 140 ms; put down, its content dims
    /// again over 200 ms and a moved card glides from the finger to its cell over 180 ms.
    static let liftedOpacity = 0.94, liftContentMs = 140, dropContentMs = 200, dropMs = 180
    /// Cards moving to new cells: 210 ms; the card being resized itself: 140 ms; the drop preview: 150 ms.
    static let reflowMs = 210, resizeMs = 140, previewMs = 150

    // MARK: the new card's reveal (WidgetReveal)

    static let revealScrollMs = 320, glowMs = 1000, reducedGlowMs = 850, revealLifetimeMs = 1900
    /// Where a revealed card's top lands under the viewport's top.
    static let revealTopGap: CGFloat = 12
    static let reducedGlow = 0.8

    /// The glow's strength `elapsedMs` into its second: up over the first quarter, back down over the rest, each eased
    /// (smoothstep).
    static func glowStrength(elapsedMs: Double) -> Double {
        let t = min(1, max(0, elapsedMs / Double(glowMs)))
        let phase = t < 0.25 ? t / 0.25 : 1 - (t - 0.25) / 0.75
        return phase * phase * (3 - 2 * phase)
    }

    /// The scroll offset that reveals a card (WidgetReveal.begin), or nil when any of it already shows. `card` is in the
    /// scroll view's content coordinates; the viewport is the scroll view's bounds less its insets.
    static func revealOffset(card: CGRect, offset: CGFloat, viewHeight: CGFloat, insetTop: CGFloat, insetBottom: CGFloat,
                             contentHeight: CGFloat) -> CGFloat? {
        let top = offset + insetTop, bottom = offset + viewHeight - insetBottom
        guard card.maxY <= top || card.minY >= bottom else { return nil }
        let lowest = -insetTop, highest = max(lowest, contentHeight + insetBottom - viewHeight)
        let target = min(highest, max(lowest, card.minY - insetTop - revealTopGap))
        return target == offset ? nil : target
    }

    // MARK: the removal ghost (WidgetRemovalEffect)

    static let removalMs = 200
    /// The ghost shrinks by up to 16% as it fades; eight puffs bloom out from 42% of the card's half-size, 14 pt further,
    /// 9 pt across at most.
    static let ghostShrink: CGFloat = 0.16, puffRadius: CGFloat = 9, puffTravel: CGFloat = 14

    struct Puff: Equatable { let center: CGPoint; let radius: CGFloat; let alpha: Double }

    /// The eight puffs at progress t (0...1) around a card of `size` (its centre at the size's middle); none before the
    /// bloom starts (t < .08) or once it has ended.
    static func puffs(t: Double, size: CGSize) -> [Puff] {
        let bloom = min(1, max(0, (t - 0.08) / 0.92))
        guard bloom > 0, bloom < 1 else { return [] }
        let radius = puffRadius * CGFloat(0.45 + 0.8 * bloom)
        let alpha = 105.0 / 255 * sin(Double.pi * bloom)
        return (0..<8).map { i in
            let angle = Double.pi * (Double(i) / 4 + 0.125)
            let x = size.width / 2 + CGFloat(cos(angle)) * (size.width * 0.42 + puffTravel * CGFloat(bloom))
            let y = size.height / 2 + CGFloat(sin(angle)) * (size.height * 0.42 + puffTravel * CGFloat(bloom))
            return Puff(center: CGPoint(x: x, y: y), radius: radius, alpha: alpha)
        }
    }
}

/// A card's jiggle: its angle from a shared start, redrawn each frame while it jiggles; still (0°) with no start. The
/// card's content isn't redrawn, only turned, and its layout and touch targets stay put (Tile.draw: a drawing cue only).
struct WidgetJiggle: ViewModifier {
    let id: String
    let start: Date?

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: start == nil)) { context in
            content.rotationEffect(.degrees(start.map { WidgetsEditMotion.jiggleAngle(elapsedMs: context.date.timeIntervalSince($0) * 1000, id: id) } ?? 0))
        }
    }
}

/// WidgetReveal's glow: white strokes in five passes (the widest faintest) round the card, 5 pt in, 18 pt corners.
struct WidgetRevealGlow: View {
    let strength: Double

    var body: some View {
        GeometryReader { proxy in
            let inset: CGFloat = 5
            let rect = CGRect(origin: .zero, size: proxy.size).insetBy(dx: inset, dy: inset)
            let radius = min(18, min(rect.width, rect.height) / 2)
            ZStack {
                ForEach(Array((0...4).reversed()), id: \.self) { pass in
                    RoundedRectangle(cornerRadius: radius, style: .circular)
                        .stroke(Color.white.opacity(strength * Double(pass == 0 ? 210 : 14 + (4 - pass) * 5) / 255),
                                lineWidth: 1.5 + CGFloat(pass) * 1.7)
                        .frame(width: max(0, rect.width), height: max(0, rect.height))
                        .position(x: rect.midX, y: rect.midY)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The removal ghost at progress t: the card's picture shrinking and fading where it was, and the puffs (muted).
struct WidgetRemovalGhostLook: ViewModifier, Animatable {
    var t: Double
    var animatableData: Double {
        get { t }
        set { t = newValue }
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(1 - WidgetsEditMotion.ghostShrink * CGFloat(min(1, max(0, t))))
            .opacity(1 - min(1, max(0, t)))
            .overlay {
                GeometryReader { proxy in
                    ForEach(Array(WidgetsEditMotion.puffs(t: t, size: proxy.size).enumerated()), id: \.offset) { _, puff in
                        Circle()
                            .fill(RadialGradient(stops: [.init(color: VoltPalette.muted, location: 0), .init(color: VoltPalette.muted, location: 0.35),
                                                         .init(color: VoltPalette.muted.opacity(0), location: 1)],
                                                 center: .center, startRadius: 0, endRadius: puff.radius))
                            .opacity(puff.alpha)
                            .frame(width: 2 * puff.radius, height: 2 * puff.radius)
                            .position(puff.center)
                    }
                }
            }
    }
}

/// The ghost's run: its progress goes 0 -> 1 over 200 ms on (.2, 0, .2, 1) as it appears.
struct WidgetRemovalGhost<Card: View>: View {
    @ViewBuilder let card: Card
    @State private var t = 0.0

    var body: some View {
        card
            .modifier(WidgetRemovalGhostLook(t: t))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                // Shown only with Reduce Motion off (WidgetsGrid draws no ghost otherwise).
                withAnimation(.timingCurve(0.2, 0, 0.2, 1, duration: Double(WidgetsEditMotion.removalMs) / 1000)) { t = 1 }
            }
    }
}

/// The reveal's scroll (WidgetReveal.begin): finds the page's scroll view through the grid's marker, brings the card's top
/// 12 pt under the viewport's top if none of it shows (320 ms on (.2, 0, .2, 1); at once with Reduce Motion), then hands
/// over to the glow. The rider's own scroll, or anything that cancels it, stops it where it is; it never outlives 1.9 s.
final class WidgetRevealRun: NSObject {
    private var animator: UIViewPropertyAnimator?
    private weak var scroll: UIScrollView?
    private weak var marker: UIView?
    private var token = 0
    private var cancelled: (() -> Void)?
    /// Any touch landing on the grid ends the run, a plain tap on a card too (Grid.dispatchTouchEvent's ACTION_DOWN:
    /// cancelWidgetReveal). It only watches: it never takes the touch from the card or the scroll.
    private(set) var touchWatch: WidgetTouchDown?
    /// Whether a run (its scroll or its glow) is under way.
    var running: Bool { cancelled != nil }

    /// frame: the card in the grid's coordinates. glow: the scroll is done (or none was needed).
    func start(frame: CGRect, edge: WidgetEdgeScroll, reduce: Bool, glow: @escaping () -> Void, cancelled: @escaping () -> Void) {
        cancel()
        token += 1
        let mine = token
        self.cancelled = cancelled
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(WidgetsEditMotion.revealLifetimeMs) / 1000) { [weak self] in
            guard let self, self.token == mine else { return }
            self.cancel()
        }
        guard let scroll = edge.scroll, let marker = edge.marker else { finish(mine, glow); return }
        self.scroll = scroll
        self.marker = marker
        scroll.panGestureRecognizer.addTarget(self, action: #selector(panned(_:)))
        let watch = WidgetTouchDown { [weak self] point in self?.touched(at: point) }
        scroll.addGestureRecognizer(watch)
        touchWatch = watch
        let card = marker.convert(frame, to: scroll)
        let inset = scroll.adjustedContentInset
        guard let target = WidgetsEditMotion.revealOffset(card: card, offset: scroll.contentOffset.y, viewHeight: scroll.bounds.height,
                                                          insetTop: inset.top, insetBottom: inset.bottom,
                                                          contentHeight: scroll.contentSize.height) else { finish(mine, glow); return }
        if reduce {
            scroll.contentOffset.y = target
            finish(mine, glow)
            return
        }
        let run = UIViewPropertyAnimator(duration: Double(WidgetsEditMotion.revealScrollMs) / 1000,
                                         timingParameters: UICubicTimingParameters(controlPoint1: CGPoint(x: 0.2, y: 0), controlPoint2: CGPoint(x: 0.2, y: 1)))
        run.addAnimations { scroll.contentOffset.y = target }
        run.addCompletion { [weak self] position in
            guard let self, self.token == mine, position == .end else { return }
            self.finish(mine, glow)
        }
        animator = run
        run.startAnimation()
    }

    /// The glow takes over: the scroll part is done (the glow still ends with the lifetime cap or a cancel).
    private func finish(_ mine: Int, _ glow: () -> Void) {
        guard token == mine else { return }
        animator = nil
        glow()
    }

    @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
        if recognizer.state == .began { cancel() }
    }

    /// A touch went down at `point` (in the scroll view): inside the grid it ends the run.
    func touched(at point: CGPoint) {
        guard let scroll, let marker else { return }
        if WidgetRevealRun.onGrid(scroll.convert(point, to: marker), grid: marker.bounds) { cancel() }
    }

    /// Whether a touch at `point` (in the grid's coordinates) is on the grid.
    static func onGrid(_ point: CGPoint, grid: CGRect) -> Bool { grid.contains(point) }

    /// Stops the run where it is (WidgetReveal.cancel); idempotent.
    func cancel() {
        token += 1
        if let animator, animator.state == .active { animator.stopAnimation(true) }
        animator = nil
        scroll?.panGestureRecognizer.removeTarget(self, action: #selector(panned(_:)))
        // Taken off after the touch that may be ending it has been handed on (never mid-dispatch).
        if let watch = touchWatch { DispatchQueue.main.async { watch.view?.removeGestureRecognizer(watch) } }
        touchWatch = nil
        scroll = nil
        marker = nil
        let done = cancelled
        cancelled = nil
        done?()
    }
}

/// A recognizer that only reports where each touch goes down and then fails at once, so the touch carries on to the card
/// or the scroll as if it weren't there (no delay, no cancel, recognised beside every other recognizer).
final class WidgetTouchDown: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private let down: (CGPoint) -> Void

    init(_ down: @escaping (CGPoint) -> Void) {
        self.down = down
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        let point: CGPoint? = view.flatMap { v in touches.first.map { $0.location(in: v) } }
        state = .failed
        if let point { down(point) }
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
