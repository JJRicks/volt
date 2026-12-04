// Clean Home's status line (DashboardScreen.updateStatus): "Connected · Sport" in the muted style, no dot; "Connecting…"
// with its spinner; "Disconnected · last seen 14:05"; "Scooter off · Turn the scooter on to use it" while the scooter is
// switched off and only answering. Each is a narrow-label ladder (HomeStatusLine.rungs): the first rung that fits on one
// line shows. The owner check's wording is in the connection's details, not here.

import SwiftUI
import VoltKit

struct HomeStatusText: View {
    let state: DashboardState

    var body: some View {
        let words = HomeStatusText.words(state)
        HStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                ForEach(Array(words.rungs.enumerated()), id: \.offset) { _, rung in
                    Text(rung).lineLimit(1).fixedSize()
                }
                Text(words.rungs.last ?? "").lineLimit(1).truncationMode(.tail)
            }
            if state.busy { ProgressView().controlSize(.mini).accessibilityHidden(true) }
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
