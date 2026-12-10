// The Hub's search page (HubSearchScreen.java), opened by Home's search button: one field that finds any page, setting
// or control, live reading (with its value now) or ride by name, each result with the path of pages it lives in.
// Tapping a result opens its page, which brings the row on screen and flashes it once (SearchLanding); a reading opens
// Data's Readings with that row alone (StatsScreen.pinned), a ride opens its details. While the field is empty the page lists Home's seven subjects.
//
// As the Layout Plan's mock-up: the field at the very top with Cancel beside it and no page header (HubSearch.headerHidden
// with Cancel), the groups right under it with no count line (only "No matches"; the count is spoken with the field),
// no icon tiles, a reading's value bold at the end with no chevron, every other result ending in a chevron, a value too
// wide to sit beside the name under it (HubSearch.valueBelow). SearchFocus: scrolling the results or opening one puts
// the keyboard away.
//
// Differences: Android's tabletop-posture pane (a folding phone's hinge) has no iPhone counterpart; a saved reading's
// "Last seen" line under its value waits for the readings' own capture times (the page's connection line says it).

import Combine
import SwiftUI
import VoltKit

struct HubSearchScreen: View {
    /// The saved rides, watched so they join the results once read.
    @ObservedObject var rides: RideController
    /// The text to start with (renders).
    var initialQuery = ""
    /// Home's button opens it with the cursor in the field (renders open it without the keyboard).
    var focusOnOpen = true
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @State private var query = ""
    @State private var started = false
    /// Counts the connection's changes: a model that connects or changes re-runs the search (HubSearchScreen.refresh's
    /// offered key), and a live reading's value is written again.
    @State private var changes = 0
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(UnitPreferences.temperatureKey) private var temperature = UnitPreferences.temperatureDefault

    /// View tags (accessibility identifiers), as Android's: the field, its Cancel, the count, the results, each result.
    static let tagField = "hub-search-field", tagCancel = "hub-search-cancel", tagCount = "hub-search-count", tagResults = "hub-search-results"
    static func tag(_ entry: HubSearch.Entry) -> String { "hub-search-" + entry.id }

    var body: some View {
        let searching = !HubSearch.normalize(query).isEmpty
        let results = searching ? found : []
        // Search keeps to the page column on a wide window, its field with it (PageColumn.capped: every page but Home and
        // the paned ones); the scroll view and background keep the window.
        let column = VoltPageColumn.maxWidth(page: HubPages.search, typeSize: typeSize)
        VStack(spacing: 0) {
            top(count: searching ? results.count : nil).pageColumn(column)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !searching {
                        CleanSubjectsList()
                    } else {
                        SearchResults(found: results, open: open)
                    }
                }
                .padding(.horizontal, VoltMetrics.pageSide)
                .pageColumn(column)
                .padding(.bottom, 24)
            }
            // SearchFocus: touching the results puts the keyboard away: a scroll at once, and a tap anywhere outside the
            // field (a result, the list's empty room) as it lands, while the tap still does what it does (C23).
            .scrollDismissesKeyboard(.immediately)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { if focused { focused = false } })
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        // The edge swipe back, which iOS turns off with the bar hidden: as Android's Back, it first clears a search being
        // typed and leaves only from an empty field (HubSearchScreen.back; parity A21). VoiceOver's escape does the same.
        .background(SetupSwipeBack(enabled: true, holds: { HubSearchScreen.backClears(query) }, step: { query = "" }).frame(width: 0, height: 0))
        .accessibilityAction(.escape) { if !clearsFirst(), !router.path.isEmpty { router.path.removeLast() } }
        .onReceive(model.connection?.objectWillChange.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()) { _ in changes &+= 1 }
        .onAppear {
            rides.open()
            guard !started else { return }
            started = true
            // A rebuilt stack's Search keeps what was typed (SearchLanding.query); a fresh one starts with initialQuery.
            query = SearchLanding.shared.query.isEmpty ? initialQuery : SearchLanding.shared.query
            // Home's search button: the cursor in the field and the keyboard up (MainActivity.focusPageSearch).
            if query.isEmpty && focusOnOpen { DispatchQueue.main.async { focused = true } }
        }
        .onChange(of: query) { _, now in SearchLanding.shared.query = now }
    }

    /// HubSearchScreen.back: a query clears first (true); an empty one lets Back leave (false).
    static func backClears(_ query: String) -> Bool { !query.isEmpty }

    private func clearsFirst() -> Bool {
        guard HubSearchScreen.backClears(query) else { return false }
        query = ""
        return true
    }

    /// Everything that matches now (re-run as the model, its connection or the rides change).
    private var found: [HubSearch.Entry] {
        _ = changes
        return HubSearch.search(model.searchIndex(units: units, temperature: temperature), query)
    }

    private func top(count: Int?) -> some View {
        HStack(spacing: 0) {
            SearchField(query: $query, focused: $focused, count: count)
            Button { if !router.path.isEmpty { router.path.removeLast() } } label: {
                // HubSearchScreen's Cancel: medium, in the accent itself.
                Text(L.cancel)
                    .font(VoltTypeSpec(.medium, 15, .body).font)
                    .foregroundStyle(VoltPalette.accent)
                    .frame(minHeight: 48)
                    .padding(.leading, 14).padding(.trailing, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.voltRow)
            .accessibilityIdentifier(HubSearchScreen.tagCancel)
        }
        // Ui.searchLayout: 4 dp above, 12 dp below.
        .padding(.top, 4)
        .padding(.bottom, 12)
        .padding(.horizontal, VoltMetrics.pageSide)
    }

    private func open(_ entry: HubSearch.Entry) {
        guard let place = SearchDestination.place(entry) else { return }
        // The keyboard would cover the page that opens.
        focused = false
        SearchLanding.shared.ask(page: place.route.page, anchor: place.anchor)
        if entry.target == .reading, let key = entry.anchor { SearchLanding.shared.askReading(key) }
        if entry.target == .inspect, let key = entry.anchor { SearchLanding.shared.askInspect(key) }
        router.path.append(place.route)
    }
}

/// The field (HubSearchScreen.styleField): Ui.styleSearch's surface, 14 pt corners, the muted magnifier, 14 pt text, 48 pt
/// tall; the long placeholder only where it fits whole, else "Search" (HubSearch.longHintFits).
private struct SearchField: View {
    @Binding var query: String
    var focused: FocusState<Bool>.Binding
    /// The results found, spoken with the field; nil while it's empty.
    let count: Int?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let font = VoltTypeSpec(.regular, 14, .body)
        HStack(spacing: 10) {
            VoltLineIcon(key: "search", size: 18)
                .foregroundStyle(VoltPalette.muted)
                .accessibilityHidden(true)
            ZStack(alignment: .leading) {
                if query.isEmpty {
                    // The long placeholder where it fits whole, else the short one: never cut.
                    ViewThatFits(in: .horizontal) {
                        Text(HubSearch.hint).lineLimit(1)
                        Text(HubPages.title(HubPages.search) ?? "").lineLimit(1)
                    }
                    .font(font.font)
                    .foregroundStyle(VoltPalette.muted)
                    .accessibilityHidden(true)
                }
                TextField("", text: $query)
                    .font(font.font)
                    .foregroundStyle(VoltPalette.text)
                    .focused(focused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityLabel(HubSearch.fieldDescription)
                    // What was typed, then the results found (round 1 F02).
                    .accessibilityValue(([query] + [count.map { $0 == 0 ? HubSearch.none : HubSearch.count($0) }])
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
                    .accessibilityIdentifier(HubSearchScreen.tagField)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 48)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.surface))
        .contentShape(Rectangle())
        .onTapGesture { focused.wrappedValue = true }
    }
}

/// The results in their groups, each group's label over its card; "No matches" when there are none.
private struct SearchResults: View {
    let found: [HubSearch.Entry]
    let open: (HubSearch.Entry) -> Void

    var body: some View {
        if HubSearch.countShown(found.count) {
            Text(HubSearch.none)
                .font(VoltType.caption.font)
                .foregroundStyle(VoltPalette.muted)
                .padding(.leading, 3)
                .padding(.bottom, 8)
                .accessibilityIdentifier(HubSearchScreen.tagCount)
        }
        let groups: [(HubSearch.Kind, [HubSearch.Entry])] = HubSearch.Kind.allCases.compactMap { kind in
            let entries = found.filter { $0.kind == kind }
            return entries.isEmpty ? nil : (kind, entries)
        }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.element.0) { index, group in
                heading(group.0)
                    // The first label sits under the field, whose 12 pt margin already parts them.
                    .padding(.top, index == 0 ? 2 : 14)
                    .padding(.bottom, 6)
                VoltCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(group.1.enumerated()), id: \.element.id) { i, entry in
                            if i > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
                            SearchResultRow(entry: entry, open: open)
                        }
                    }
                    .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                    .padding(.vertical, VoltMetrics.groupCardPaddingVertical)
                }
            }
        }
        .accessibilityIdentifier(HubSearchScreen.tagResults)
    }

    /// Ui.sectionLabel's look; readings say "Readings" (Data's tab) when every one shown is a saved value.
    private func heading(_ kind: HubSearch.Kind) -> some View {
        let title = kind == .reading && HubSearch.readingsAllSaved(found) ? TextCatalog.string("stats_tab_readings") : HubSearch.groupTitle(kind)
        return Text(title.uppercased(with: SearchFold.locale))
            .font(VoltType.sectionLabel.font)
            .tracking(VoltType.sectionTracking)
            .foregroundStyle(VoltPalette.muted)
            .padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A result as the mock-up draws it: its name over its path ("Battery & charging › Battery modes"), a reading's value at
/// the end (bold, muted when saved) or a ride's date and distance (quiet), then a chevron unless it's a reading.
private struct SearchResultRow: View {
    let entry: HubSearch.Entry
    let open: (HubSearch.Entry) -> Void
    @State private var width: CGFloat = 0
    @State private var taps = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    /// HubSearchScreen's spacing: the gap before the value, the chevron and the gap before it.
    static let valueGap: CGFloat = 10, chevron: CGFloat = 15, chevronGap: CGFloat = 8

    var body: some View {
        let strong = HubSearch.valueStrong(entry.kind)
        let valueFont = strong ? VoltTypeSpec(.semibold, 14, .subheadline) : VoltTypeSpec(.regular, 13, .subheadline)
        let value = entry.value?() ?? ""
        let chevron = entry.kind != .reading
        let content = Float(width - SearchResultRow.valueGap - (chevron ? SearchResultRow.chevron + SearchResultRow.chevronGap : 0))
        let measured = Float((value as NSString).size(withAttributes: [.font: valueFont.uiFont(typeSize)]).width)
        let below = !value.isEmpty && HubSearch.valueBelow(measured, width > 0 ? content : 0)
        let saved = entry.live.map { !$0() } ?? false
        let colour: Color = entry.live == nil ? (strong ? VoltPalette.text : VoltPalette.muted) : saved ? VoltPalette.muted : VoltPalette.text
        // The caption's column: the row less the chevron, and less the value where it sits beside the name (round 1 F06).
        let column = width - (chevron ? SearchResultRow.chevron + SearchResultRow.chevronGap : 0)
            - (!below && !value.isEmpty ? CGFloat(measured) + SearchResultRow.valueGap : 0)
        let captionText = caption(room: column)
        Button {
            taps += 1
            open(entry)
        } label: {
            HStack(alignment: .center, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(entry.shown ?? "")
                        .font(VoltTypeSpec(.medium, 15.5, .body).font)
                        .foregroundStyle(VoltPalette.text)
                        .lineLimit(2)
                    if let caption = captionText {
                        Text(caption)
                            .font(VoltType.cardCaption.font)
                            .foregroundStyle(VoltPalette.muted)
                            .lineLimit(2)
                            .padding(.top, 1)
                    }
                    if below {
                        Text(value).font(valueFont.font).foregroundStyle(colour).lineLimit(3).padding(.top, 3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !below && !value.isEmpty {
                    Text(value)
                        .font(valueFont.font)
                        .foregroundStyle(colour)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .padding(.leading, SearchResultRow.valueGap)
                }
                if chevron {
                    VoltLineIcon(key: "chevron", size: SearchResultRow.chevron)
                        .foregroundStyle(VoltPalette.muted)
                        .padding(.leading, SearchResultRow.chevronGap)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .combine)
        // A saved reading is told apart by more than its colour: ", last seen" after its value (round 1 F04).
        .accessibilityLabel(Text(([entry.shown, captionText, value.isEmpty ? nil : value] as [String?]).compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: ", ") + (saved ? TextCatalog.string("dashboard_model_tile_desc_last_seen") : "")))
        .accessibilityIdentifier(HubSearchScreen.tag(entry))
        // Haptics.tick on a result's tap.
        .voltSensoryFeedback(.selection, trigger: taps)
    }

    /// HubSearch.captionText over HubSearch.captionPages' titles, each title kept whole when it fits one caption line
    /// of the caption's own column. A row the iPhone draws on another page names that page's path (round 1 F05).
    private func caption(room: CGFloat) -> String? {
        let moved = entry.anchor.flatMap { SearchDestination.movedOnPhone[$0] }
        let pages = moved.map { Array(HubPages.path($0).dropFirst()) } ?? HubSearch.captionPages(entry)
        let titles: [String?] = pages.map { HubPages.title($0) }
        let font = VoltType.cardCaption.uiFont(typeSize)
        return HubSearch.captionText(titles) { title in
            room <= 0 || (title as NSString).size(withAttributes: [.font: font]).width <= room
        }
    }
}
