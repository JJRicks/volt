// The Live Activity's views: the lock screen (and banner) and the Dynamic Island's parts. Compiled into the extension
// (VoltLiveWidget) and the app (its render scene and tests draw them). They draw the state as given: no formatting, no
// words of their own. Text is never shrunk; a long scooter name truncates in the middle; the button is at least 44 pt.

import AppIntents
import SwiftUI

enum VoltLiveStyle {
    /// The island's text stops growing here (as iOS's own island text does), so its narrow regions never cut a word.
    static let islandLargest = DynamicTypeSize.xxxLarge
    /// The lock-screen card's text stops growing here, so it stays inside iOS's ~160 pt lock-screen height
    /// (LiveActivityRenderTests measures every state); the default size is unchanged.
    static let lockLargest = DynamicTypeSize.xxLarge
    /// iOS's lock-screen height for a Live Activity (about 160 pt).
    static let lockHeight: CGFloat = 160
    static let accent = Color(red: 0xD3 / 255, green: 0x25 / 255, blue: 0x2A / 255)
    static func saira(_ size: CGFloat, _ weight: String = "Saira-Medium", relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(weight, size: size, relativeTo: style)
    }
}

extension VoltLiveAttributes.ContentState {
    /// What the view draws: the stale form when iOS says stale or the link was down when sent; `bare` when that form
    /// drops the clock and the button (every hold but a ride being recorded).
    func lost(_ stale: Bool) -> Bool { stale || linkDown }
    func bare(_ stale: Bool, now: Date = Date()) -> Bool { lost(stale) && (!staleKeeps || ended(stale, now: now)) }
    /// Stale with an automatic end planned whose time has come: the ride is shown ended. Compared with now (#731 r3
    /// F01): a card turned stale early (a refusal re-stamps it) still shows the ride until its end.
    func ended(_ stale: Bool, now: Date = Date()) -> Bool {
        guard stale, endedTitle != nil, let end = plannedEnd else { return false }
        return now >= end
    }
    /// The stale form's title: the ride ended, or the hold's own.
    func lostTitle(_ stale: Bool, now: Date = Date()) -> String { ended(stale, now: now) ? endedTitle ?? staleTitle : staleTitle }
    /// VoiceOver's reading: with a ride clock, the running time itself (a timer text, so it never freezes between
    /// updates) between the app's words; otherwise the app's words.
    func spoken(_ stale: Bool) -> Text {
        if ended(stale) { return Text(lostTitle(stale) + ", " + staleText) }
        if let before = spokenBefore, let range = clockRange, let after = lost(stale) ? staleSpokenAfter : spokenAfter {
            return Text(before) + Text(timerInterval: range, countsDown: false) + Text(after)
        }
        return Text(lost(stale) ? staleAccessibility : accessibility)
    }
    /// The ride clock's range: it stops at a planned automatic end.
    var clockRange: ClosedRange<Date>? {
        guard let start = clockStart else { return nil }
        guard let end = plannedEnd, end > start else { return start...Date.distantFuture }
        return start...end
    }
}

/// The lock screen (and the banner). iOS gives it about 160 pt of height (`lockHeight`), so the first of these layouts
/// that fits there is drawn (ViewThatFits): the details and the button side by side under a full-width title; the
/// button beside the title and the details full width under it; the same without the scooter's name; and last, at the
/// largest sizes only, the first arrangement without the name and with the title and the details limited to two lines
/// each (ending in "…", never a word broken). The type stops
/// growing at `lockLargest`; the default size is Android's.
struct VoltLiveLockScreen: View {
    enum Layout: CaseIterable { case beside, buttonUp, buttonUpNoName, limited }
    let key: String
    let state: VoltLiveAttributes.ContentState
    let stale: Bool
    /// Tests: one layout alone (nil: the first that fits).
    var only: Layout?

    var body: some View {
        if let only {
            // Tests: one layout at its own height.
            card(only).dynamicTypeSize(...VoltLiveStyle.lockLargest)
        } else {
            ViewThatFits(in: .vertical) { ForEach(Layout.allCases, id: \.self) { card($0) } }
                .frame(maxHeight: VoltLiveStyle.lockHeight, alignment: .top)
                .dynamicTypeSize(...VoltLiveStyle.lockLargest)
        }
    }

    private func card(_ layout: Layout) -> some View {
        let limit: Int? = layout == .limited ? 2 : nil
        // The button beside the title only in the middle two: the last keeps the title full width, so with its lines
        // limited no word is ever broken.
        let up = layout == .buttonUp || layout == .buttonUpNoName
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: state.bare(stale) ? "exclamationmark.triangle" : state.symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(state.bare(stale) ? Color.secondary : VoltLiveStyle.accent)
                    .frame(minWidth: 28)
                    .accessibilityHidden(true)
                Text(state.lost(stale) ? state.lostTitle(stale) : state.title)
                    .font(VoltLiveStyle.saira(16, "Saira-SemiBold", relativeTo: .headline))
                    .lineLimit(limit)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(state.spoken(stale))
                if up && !state.bare(stale) { VoltLiveButton(key: key, state: state) }
            }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    VoltLiveDetail(state: state, stale: stale, lineLimit: limit)
                    if !state.scooterName.isEmpty && (layout == .beside || layout == .buttonUp) {
                        Text(state.scooterName)
                            .font(VoltLiveStyle.saira(13, "Saira-Regular", relativeTo: .footnote))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if state.saving && !state.lost(stale) { ProgressView().progressViewStyle(.linear).tint(VoltLiveStyle.accent) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
                if !up && !state.bare(stale) { VoltLiveButton(key: key, state: state) }
            }
        }
        .padding(14)
    }
}

/// The line under the title: the clock and the reading, the hold's text, or (stale) what is known; a ride keeps its
/// running clock then, with its distance as last seen.
struct VoltLiveDetail: View {
    let state: VoltLiveAttributes.ContentState
    let stale: Bool
    /// The lock screen's last layout limits the lines (nil: as many as needed).
    var lineLimit: Int? = nil

    var body: some View {
        let text = state.lost(stale) ? state.staleText : state.text
        Group {
            if state.bare(stale) {
                Text(state.staleText)
            } else if let range = state.clockRange, state.lost(stale) {
                // The ride's clock runs on; the distance, last seen, on its own line (the narrow-label ladder: the full
                // words when they fit on one line, then the short ones, then the full words wrapped).
                VStack(alignment: .leading, spacing: 0) {
                    Text(timerInterval: range, countsDown: false).monospacedDigit()
                    ViewThatFits(in: .horizontal) {
                        Text(state.staleText).fixedSize()
                        if let short = state.staleTextShort { Text(short).fixedSize() }
                        Text(state.staleText)
                    }
                }
            } else if let range = state.clockRange {
                HStack(spacing: 6) {
                    Text(timerInterval: range, countsDown: false).monospacedDigit()
                    if let text { Text("·"); Text(text) }
                }
            } else if let text {
                Text(text)
            }
        }
        .font(VoltLiveStyle.saira(15, "Saira-Regular", relativeTo: .subheadline))
        .foregroundStyle(.secondary)
        .lineLimit(lineLimit)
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

/// The compact island's trailing reading (or the clock); stale, a ride's clock and otherwise a warning sign.
struct VoltLiveCompactReading: View {
    let state: VoltLiveAttributes.ContentState
    let stale: Bool

    var body: some View {
        if state.bare(stale) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary).accessibilityLabel(state.staleText)
        } else if let reading = state.reading, !state.lost(stale) {
            Text(reading).font(VoltLiveStyle.saira(14, "Saira-SemiBold", relativeTo: .footnote)).monospacedDigit().lineLimit(1)
        } else if let range = state.clockRange {
            Text(timerInterval: range, countsDown: false)
                .font(VoltLiveStyle.saira(14, "Saira-SemiBold", relativeTo: .footnote)).monospacedDigit().frame(maxWidth: 64)
        }
    }
}

struct VoltLiveIcon: View {
    let state: VoltLiveAttributes.ContentState
    let stale: Bool
    var body: some View {
        Image(systemName: state.bare(stale) ? "exclamationmark.triangle" : state.symbol)
            .foregroundStyle(state.bare(stale) ? Color.secondary : VoltLiveStyle.accent)
            .accessibilityLabel(state.lost(stale) ? state.lostTitle(stale) : state.title)
    }
}

/// The expanded island's lower part: the clock and reading, the scooter, and the button beside them, or under them when
/// they wouldn't fit (ViewThatFits picks).
struct VoltLiveExpandedBottom: View {
    let key: String
    let state: VoltLiveAttributes.ContentState
    let stale: Bool
    let stacked: Bool

    var body: some View {
        let words = VStack(alignment: .leading, spacing: 2) {
            VoltLiveDetail(state: state, stale: stale)
            if !state.scooterName.isEmpty {
                Text(state.scooterName).font(VoltLiveStyle.saira(13, "Saira-Regular", relativeTo: .footnote))
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
        if stacked {
            VStack(alignment: .leading, spacing: 8) {
                words
                if !state.bare(stale) { VoltLiveButton(key: key, state: state) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .center, spacing: 12) {
                words.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                if !state.bare(stale) { VoltLiveButton(key: key, state: state) }
            }
        }
    }
}
