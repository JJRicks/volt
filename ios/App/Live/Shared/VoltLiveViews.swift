// The Live Activity's views: the lock screen (and banner) and the Dynamic Island's parts. Compiled into the extension
// (VoltLiveWidget) and the app (its render scene and tests draw them). They draw the state as given: no formatting, no
// words of their own. Text is never shrunk; a long scooter name truncates in the middle; the button is at least 44 pt.

import AppIntents
import SwiftUI

enum VoltLiveStyle {
    static let accent = Color(red: 0xD3 / 255, green: 0x25 / 255, blue: 0x2A / 255)
    static func saira(_ size: CGFloat, _ weight: String = "Saira-Medium", relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(weight, size: size, relativeTo: style)
    }
}

/// The lock screen and the expanded island's body.
struct VoltLiveLockScreen: View {
    let key: String
    let state: VoltLiveAttributes.ContentState
    let stale: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: stale ? "exclamationmark.triangle" : state.symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(stale ? Color.secondary : VoltLiveStyle.accent)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(stale ? state.staleTitle : state.title)
                    .font(VoltLiveStyle.saira(16, "Saira-SemiBold", relativeTo: .headline))
                    .fixedSize(horizontal: false, vertical: true)
                VoltLiveDetail(state: state, stale: stale)
                if !state.scooterName.isEmpty {
                    Text(state.scooterName)
                        .font(VoltLiveStyle.saira(13, "Saira-Regular", relativeTo: .footnote))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if state.saving && !stale { ProgressView().progressViewStyle(.linear).tint(VoltLiveStyle.accent) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(stale ? state.staleTitle + ", " + state.staleText : state.accessibility)
            if !stale { VoltLiveButton(key: key, state: state) }
        }
        .padding(16)
    }
}

/// The line under the title: the clock and the reading, the hold's text, or (stale) the lost link's words.
struct VoltLiveDetail: View {
    let state: VoltLiveAttributes.ContentState
    let stale: Bool

    var body: some View {
        Group {
            if stale {
                Text(state.staleText)
            } else if let start = state.clockStart {
                HStack(spacing: 6) {
                    Text(timerInterval: start...Date.distantFuture, countsDown: false).monospacedDigit()
                    if let text = state.text { Text("·"); Text(text) }
                }
            } else if let text = state.text {
                Text(text)
            }
        }
        .font(VoltLiveStyle.saira(15, "Saira-Regular", relativeTo: .subheadline))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The one button (Stop recording, Disconnect, Schedule now, Cancel test), run by the app (VoltLiveActionIntent).
struct VoltLiveButton: View {
    let key: String
    let state: VoltLiveAttributes.ContentState

    var body: some View {
        if let label = state.actionLabel {
            Button(intent: VoltLiveActionIntent(action: state.action, key: key)) {
                Text(label)
                    .font(VoltLiveStyle.saira(15, "Saira-SemiBold", relativeTo: .subheadline))
                    .fixedSize()
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(VoltLiveStyle.accent)
            .accessibilityLabel(state.actionAccessibility ?? label)
        }
    }
}

/// The compact island's trailing reading (or the clock), and nothing when stale.
struct VoltLiveCompactReading: View {
    let state: VoltLiveAttributes.ContentState
    let stale: Bool

    var body: some View {
        if stale {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary).accessibilityLabel(state.staleText)
        } else if let reading = state.reading {
            Text(reading).font(VoltLiveStyle.saira(14, "Saira-SemiBold", relativeTo: .footnote)).monospacedDigit().lineLimit(1)
        } else if let start = state.clockStart {
            Text(timerInterval: start...Date.distantFuture, countsDown: false)
                .font(VoltLiveStyle.saira(14, "Saira-SemiBold", relativeTo: .footnote)).monospacedDigit().frame(maxWidth: 64)
        }
    }
}

struct VoltLiveIcon: View {
    let state: VoltLiveAttributes.ContentState
    let stale: Bool
    var body: some View {
        Image(systemName: stale ? "exclamationmark.triangle" : state.symbol)
            .foregroundStyle(stale ? Color.secondary : VoltLiveStyle.accent)
            .accessibilityLabel(stale ? state.staleTitle : state.title)
    }
}
