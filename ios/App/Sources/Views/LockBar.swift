// The dashboard's lock bar, as Android's Home: a rounded bar with the state word and a round knob (locked: the knob at
// the end; unlocked: at the start), and, while there's no live lock state, Android's "Lock state unknown" row with
// Connect. iOS differs in one way: a tap (VoiceOver: a double-tap) locks or unlocks instead of a slide. Every tap goes
// to ScooterConnection.lock, so the gate decides (its refusal shows in Android's words under the bar) and the readback
// confirms. While a change waits, the knob spins and a second tap does nothing.

import SwiftUI
import VoltKit

struct LockBarView: View {
    let bar: ControlPanel.LockBar
    /// Connect, shown with an unknown or last-known state when the connection is idle or stopped; nil hides it.
    let connect: (() -> Void)?
    let toggle: (_ lock: Bool) -> Void
    @ScaledMetric(relativeTo: .title3) private var scaledKnob: CGFloat = 52
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var taps = 0
    /// The knob grows with the text, up to a size that leaves the word room on one line.
    private var knob: CGFloat { min(scaledKnob, 68) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if bar.live || bar.pending { liveBar } else { offline }
            if let note = bar.note {
                Text(note)
                    .font(Saira.font(.semibold, 15, relativeTo: .subheadline))
                    .foregroundStyle(VoltPalette.accentText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        // iOS's haptics: a tap as the request goes, success on the readback, a warning for a refusal or a doubt.
        .sensoryFeedback(.impact(weight: .medium), trigger: taps)
        .sensoryFeedback(.success, trigger: bar.confirmations)
        .sensoryFeedback(.warning, trigger: bar.note) { _, note in note != nil }
    }

    private var liveBar: some View {
        Button {
            guard let target = bar.target else { return }
            taps += 1
            toggle(target)
        } label: {
            HStack(spacing: 6) {
                if bar.state == .unlocked && !bar.pending { knobView }
                // One line, never broken mid-word: the word shrinks a little at the largest sizes instead.
                Text(bar.word)
                    .font(Saira.font(.bold, 22, relativeTo: .title3))
                    .foregroundStyle(VoltPalette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity)
                if !bar.pending && !typeSize.isAccessibilitySize {
                    Image(systemName: bar.state == .unlocked ? "chevron.right" : "chevron.left")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(VoltPalette.muted)
                        .accessibilityHidden(true)
                }
                if bar.state != .unlocked || bar.pending { knobView }
            }
            .padding(6)
            .frame(maxWidth: .infinity, minHeight: knob + 12)
            .background(Capsule().fill(VoltPalette.surface))
            .overlay(Capsule().strokeBorder(VoltPalette.outline, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // While pending the bar stays at full strength (its knob spins); the tap itself does nothing (no target).
        .disabled(bar.target == nil && !bar.pending)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bar.pending ? ControlsText.lockUpdating : bar.accessibilityLabel)
        .accessibilityAddTraits(.isButton)
    }

    private var knobView: some View {
        ZStack {
            Circle().fill(bar.state == .unlocked && !bar.pending ? VoltPalette.accent : Color.white)
                .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            if bar.pending {
                ProgressView().tint(Color(white: 0.35))
            } else {
                Image(systemName: bar.state == .unlocked ? "lock.open.fill" : "lock.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(bar.state == .unlocked ? Color.white : Color(white: 0.15))
            }
        }
        .frame(width: knob, height: knob)
        .accessibilityHidden(true)
    }

    private var offline: some View {
        VoltTile(padding: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    offlineIcon
                    offlineWord
                    Spacer(minLength: 0)
                    connectButton
                }
                VStack(alignment: .leading, spacing: 10) {
                    offlineWord
                    connectButton
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var offlineIcon: some View {
        Image(systemName: "lock")
            .font(.title3)
            .foregroundStyle(VoltPalette.muted)
            .frame(width: 48, height: 48)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.raised))
            .accessibilityHidden(true)
    }

    private var offlineWord: some View {
        Text(bar.word)
            .font(Saira.font(.semibold, 18, relativeTo: .title3))
            .foregroundStyle(VoltPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var connectButton: some View {
        if let connect {
            Button(action: connect) {
                Text(L.connect)
                    .font(Saira.font(.semibold, 18, relativeTo: .body))
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(Capsule().fill(VoltPalette.accent))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .fixedSize()
        }
    }
}
