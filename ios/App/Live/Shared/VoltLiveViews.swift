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
    /// Live charging's colours (ScooterService.liveUpdateColor, ChargeLiveDial).
    static let charging = Color(red: 0xE3 / 255, green: 0x2B / 255, blue: 0x2F / 255)
    static let held = Color(red: 0xE8 / 255, green: 0xA2 / 255, blue: 0x3A / 255)
    static let staleBar = Color(red: 0x87 / 255, green: 0x89 / 255, blue: 0x82 / 255)
    static let pastLimit = Color(red: 0x9A / 255, green: 0x9C / 255, blue: 0x95 / 255)
    static let limit = Color(red: 0x5F / 255, green: 0xCB / 255, blue: 0x7E / 255)
    static func barFill(_ role: String?) -> Color { role == "HELD" ? held : role == "STALE" ? staleBar : charging }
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
        // A start past distantFuture would make a reversed range, which traps (#867 r1): no clock then.
        guard let start = clockStart, start <= Date.distantFuture else { return nil }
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
    /// One rung of the lock screen's ladder: an arrangement (the button beside the details, then beside the title, then
    /// the same without the scooter's name, then the lines limited) and the button's words (0 its full words, then its
    /// narrower rungs, actionLabelNarrow). Each whole arrangement tries every rung of the button's words before the next
    /// arrangement, so the words give way before any content does (the narrow-label ladder; Dec 3 2026: with a 12-hour
    /// clock, "Stop charge recording" beside "Done 6:27 PM · 412 W" made the charge-recording card 175 pt, over iOS's
    /// 160). The limited arrangement, last, takes the narrowest words.
    struct Layout: Hashable {
        enum Arrangement { case beside, buttonUp, buttonUpNoName, limited }
        let arrangement: Arrangement
        let rung: Int
        static let limited = Layout(arrangement: .limited, rung: Int.max)
        /// Every rung in the order tried, for a button with `narrow` narrower words.
        static func ladder(_ narrow: Int) -> [Layout] {
            [Arrangement.beside, .buttonUp, .buttonUpNoName].flatMap { a in (0...narrow).map { Layout(arrangement: a, rung: $0) } }
                + [limited]
        }
    }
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
            ViewThatFits(in: .vertical) { ForEach(Layout.ladder(state.actionLabelNarrow?.count ?? 0), id: \.self) { card($0) } }
                .frame(maxHeight: VoltLiveStyle.lockHeight, alignment: .top)
                .dynamicTypeSize(...VoltLiveStyle.lockLargest)
        }
    }

    private func card(_ layout: Layout) -> some View {
        let limit: Int? = layout.arrangement == .limited ? 2 : nil
        // The button beside the title only in the middle two: the last keeps the title full width, so with its lines
        // limited no word is ever broken.
        let up = layout.arrangement == .buttonUp || layout.arrangement == .buttonUpNoName
        let named = layout.arrangement == .beside || layout.arrangement == .buttonUp
        let short = layout.rung
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                VoltLiveIcon(state: state, stale: stale)
                    .font(.title3.weight(.semibold))
                    .frame(minWidth: 28)
                    .accessibilityHidden(true)
                Text(state.lost(stale) ? state.lostTitle(stale) : state.title)
                    .font(VoltLiveStyle.saira(16, "Saira-SemiBold", relativeTo: .headline))
                    .lineLimit(limit)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(state.spoken(stale))
                if up && !state.bare(stale) { VoltLiveButton(key: key, state: state, short: short) }
            }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    VoltLiveDetail(state: state, stale: stale, lineLimit: limit)
                    if !state.scooterName.isEmpty && named {
                        Text(state.scooterName)
                            .font(VoltLiveStyle.saira(13, "Saira-Regular", relativeTo: .footnote))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if state.saving && !state.lost(stale) { ProgressView().progressViewStyle(.linear).tint(VoltLiveStyle.accent) }
                    if state.barLevel != nil { VoltLiveBar(state: state, stale: stale).padding(.top, 4) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
                if !up && !state.bare(stale) { VoltLiveButton(key: key, state: state, short: short) }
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
    /// Which words: 0 the full ones, n the n-th of actionLabelNarrow (its last when there are fewer).
    var short = 0

    var body: some View {
        if let label = Self.words(state, short) {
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

    static func words(_ state: VoltLiveAttributes.ContentState, _ rung: Int) -> String? {
        guard rung > 0, let narrow = state.actionLabelNarrow, !narrow.isEmpty, state.actionLabel != nil else { return state.actionLabel }
        return narrow[min(rung, narrow.count) - 1]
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
    /// The compact island draws the symbol: its trailing reading already shows the level (the chip).
    var dial = true
    var body: some View {
        if dial, let percent = state.dialPercent, !state.lost(stale) {
            VoltLiveDial(percent: percent, text: state.dialText ?? "")
                .accessibilityLabel(state.title)
        } else {
            Image(systemName: state.bare(stale) ? "exclamationmark.triangle" : state.symbol)
                .foregroundStyle(state.bare(stale) ? Color.secondary : VoltLiveStyle.accent)
                .accessibilityLabel(state.lost(stale) ? state.lostTitle(stale) : state.title)
        }
    }
}

/// Live charging's dial (ChargeLiveDial, the owner's choice of 2026-11-08): the level as a red arc round a dark disc,
/// with the number inside, in the space the icon takes. The number never breaks: it shrinks to fit the ring, as the
/// dial's narrow-label rule does.
struct VoltLiveDial: View {
    let percent: Int
    let text: String
    /// A fixed size, as Android's dial is a fixed picture: it fits the island's 37 pt minimal form at every text size.
    private let size: CGFloat = 34

    var body: some View {
        let stroke = size * 15 / 192
        ZStack {
            Circle().fill(Color(red: 0x1E / 255, green: 0x1F / 255, blue: 0x1C / 255))
            Circle().inset(by: size * 15 / 192 + stroke / 2).stroke(Color(red: 0x4A / 255, green: 0x4C / 255, blue: 0x46 / 255), lineWidth: stroke)
            Circle().inset(by: size * 15 / 192 + stroke / 2)
                .trim(from: 0, to: CGFloat(Swift.max(0, Swift.min(100, percent))) / 100)
                .stroke(VoltLiveStyle.charging, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(text)
                .font(.system(size: size * 64 / 192, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(50.0 / 64.0)
                .padding(.horizontal, size * 0.17)
        }
        .frame(width: size, height: size)
    }
}

/// Live charging's bar (ChargeLiveUpdate's segments and points): the level filled in its role's colour, the track past
/// the charge limit greyed with the limit's point, or a battery alert's point; greyed while the level is last seen.
struct VoltLiveBar: View {
    let state: VoltLiveAttributes.ContentState
    let stale: Bool

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let level = CGFloat(Swift.max(0, Swift.min(100, state.barLevel ?? 0))) / 100
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.25))
                if let limit = state.barLimit {
                    Rectangle().fill(VoltLiveStyle.pastLimit.opacity(0.6))
                        .frame(width: w * CGFloat(100 - limit) / 100).offset(x: w * CGFloat(limit) / 100)
                        .clipShape(Capsule())
                }
                Capsule().fill(state.lost(stale) ? VoltLiveStyle.staleBar : VoltLiveStyle.barFill(state.barRole)).frame(width: w * level)
                if let mark = state.barLimit ?? state.barAlert {
                    Capsule().fill(state.barLimit != nil ? VoltLiveStyle.limit : VoltLiveStyle.held)
                        .frame(width: 3, height: 10).offset(x: w * CGFloat(mark) / 100 - 1.5)
                }
            }
            .frame(height: 6)
            .frame(maxHeight: .infinity)
        }
        .frame(height: 10)
        .accessibilityHidden(true)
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
