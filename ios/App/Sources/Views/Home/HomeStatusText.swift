// Clean Home's status line (DashboardScreen.updateStatus): "Connected · Sport" in the muted style, no dot; "Connecting…"
// with its spinner; "Disconnected · last seen 14:05"; "Scooter off · Turn the scooter on to use it" while the scooter is
// switched off and only answering. Each is a narrow-label ladder (HomeStatusLine.rungs): the first rung that fits on one
// line shows. The owner check's wording is in the connection's details, not here.

import SwiftUI
import VoltKit

struct HomeStatusText: View {
    let state: DashboardState
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let words = HomeStatusText.words(state)
        // Android's connectingLabel: two spaces, then Volt's spinner the line's text size across (an ImageSpan).
        let font = VoltType.homeStatus.uiFont(typeSize)
        let gap = ("  " as NSString).size(withAttributes: [.font: font]).width
        HStack(spacing: gap) {
            ViewThatFits(in: .horizontal) {
                ForEach(Array(words.rungs.enumerated()), id: \.offset) { _, rung in
                    Text(rung).lineLimit(1).fixedSize()
                }
                Text(words.rungs.last ?? "").lineLimit(1).truncationMode(.tail)
            }
            if state.busy { VoltSpinner(side: font.pointSize.rounded()).accessibilityHidden(true) }
        }
        .font(VoltType.homeStatus.font)
        .foregroundStyle(VoltPalette.muted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words.spoken)
    }

    /// The line's ladder and its spoken form for a state.
    static func words(_ state: DashboardState) -> (rungs: [String], spoken: String) {
        if state.busy { return ([HomeStatusLine.connecting], HomeStatusLine.spoken(ready: false, connecting: true, mode: nil, lastSeen: nil)) }
        if state.live {
            if state.scooterOff { return (HomeStatusLine.scooterOffRungs, HomeStatusLine.scooterOffSpoken) }
            let mode = HomeStatusLine.modeWord(state.r.driveModeLive ? state.r.driveMode : nil)
            return (HomeStatusLine.rungs(ready: true, mode: mode, lastSeen: nil),
                    HomeStatusLine.spoken(ready: true, connecting: false, mode: mode, lastSeen: nil))
        }
        // A held release: Android's rungs (ble_release_held_short, then Disconnected), spoken in full.
        if state.held {
            return ([SecurityText.heldShort, TextCatalog.string("dashboard_status_disconnected_short")], SecurityText.heldLine)
        }
        let seen: String? = state.lastSeen.map { DashboardState.lastSeenText($0) }.flatMap { $0.isEmpty ? nil : $0 }
        if state.paused {
            // The iPhone's background pause (iOS stops a backgrounded app's link): its own word, then the last-seen time.
            let line = seen.map { L.lastSeen(L.pausedInBackground, $0) } ?? L.pausedInBackground
            return ([line, L.pausedInBackground], line)
        }
        return (HomeStatusLine.rungs(ready: false, mode: nil, lastSeen: seen),
                HomeStatusLine.spoken(ready: false, connecting: false, mode: nil, lastSeen: seen))
    }
}

/// Volt's own spinner (DashboardScreen.connectingLabel's drawable, shared with Clean's status line): a 90° accent arc on
/// a raised ring, 2 pt round strokes inset 2 pt, `side` across (the text's size), one turn a second; with Reduce Motion
/// it stays still with the arc at the top (Ui.endlessMotionEnabled false: start -90°). Parity A14.
/// The lock's thumb uses it as Android's PendingSpinner (LockBarView.pendingSpinner): its ink, a faint ring of the same
/// ink, 2.5 pt strokes inset by half a stroke, a 100° arc. Pure SwiftUI, so it draws inside riding mode's night-vision
/// shader too (a UIKit ProgressView there is drawn as SwiftUI's placeholder).
struct VoltSpinner: View {
    let side: CGFloat
    var ink: Color = VoltPalette.accent
    var track: Color = VoltPalette.raised
    var stroke: CGFloat = 2
    var inset: CGFloat = 2
    var sweep: Double = 90
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The arc's start (degrees clockwise from three o'clock) `ms` into a turn: .36° a millisecond, or -90 when still.
    static func start(ms: Double, moving: Bool) -> Double {
        moving ? ms.truncatingRemainder(dividingBy: 1000) * 0.36 : -90
    }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let ms = (context.date.timeIntervalSinceReferenceDate * 1000).truncatingRemainder(dividingBy: 1000)
            let start = VoltSpinner.start(ms: ms, moving: !reduceMotion)
            Canvas { g, size in
                let rect = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
                let style = StrokeStyle(lineWidth: stroke, lineCap: .round)
                g.stroke(Path(ellipseIn: rect), with: .color(track), style: style)
                var arc = Path()
                // On screen (y down) SwiftUI's clockwise: false runs clockwise, as Canvas.drawArc does.
                arc.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                           startAngle: .degrees(start), endAngle: .degrees(start + sweep), clockwise: false)
                g.stroke(arc, with: .color(ink), style: style)
            }
        }
        .frame(width: side, height: side)
    }
}
