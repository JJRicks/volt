// All rides & compare (HubPages.RIDE_RIDES, RidesScreen's ALL mode on a phone): Compare two rides, then History with
// its count and every saved ride (twenty at a time, Show more), each opening the ride's details. The list is the rides
// controller's, read off the main thread with Android's placeholder rows; the recording isn't in it, as on Android.

import SwiftUI
import VoltKit

struct AllRidesView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        // The record card follows the link, as the Ride page's tile does.
        if let connection = model.connection {
            WatchedConnection(connection: connection) { content }
        } else {
            content
        }
    }

    private var content: some View {
        let f = model.rideFacts()
        // The phone's save as a value too: its end publishes AppModel alone, which the content doesn't watch (#885 r1 F03).
        return AllRidesContent(rides: model.rides, model: model, ready: f.ready, simulating: f.simulating, linkUp: f.link.connected,
                               saving: model.phone.isSaving)
    }
}

private struct AllRidesContent: View {
    @ObservedObject var rides: RideController
    let model: AppModel
    let ready: Bool
    let simulating: Bool
    let linkUp: Bool
    let saving: Bool
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    /// RidesScreen.visibleHistory: twenty, then twenty more with each Show more.
    @State private var visible = 20
    @State private var choosing = false
    /// The compared rides' ids: the pair is read from the saved list each time, so a rename shows at once and a deleted
    /// ride closes the comparison (#889 r1 F01).
    @State private var comparing: [String]?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stopped = rides.rides
        VoltPage(title: L.allRidesTitle, page: HubPages.rideRides) {
            // RidesScreen in every mode: the live recording card while a ride records, else the record card (Start
            // recording, Connect to record), above Compare two rides.
            if let active = rides.active {
                LiveRideCard(ride: active, latest: rides.latestPoint, error: L.ridePaused(rides.pause, full: true) ?? rides.recordingError, units: units,
                             disconnected: !linkUp, end: { rides.stop() },
                             reconnect: { if let id = model.activeScooter?.id { model.connect(id) } })
                    .voltRevealed()
            }
            AllRidesRecordCard(rides: rides, model: model, ready: ready, saving: saving)
            SettingsGroup { compareRow(stopped) }
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .lastTextBaseline) {
                    SettingsLabel(text: L.ridesHistoryLabel)
                    Spacer(minLength: 8)
                    Text(countText(stopped.count))
                        .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                        .multilineTextAlignment(.trailing)
                        .padding(.horizontal, 4)
                        .accessibilityIdentifier("all-rides-count")
                }
                switch rides.history {
                case .loading where !rides.storageFailed:
                    RideSkeleton(rides: rides)
                case .loaded where !stopped.isEmpty:
                    SettingsGroup {
                        ForEach(Array(stopped.prefix(visible).enumerated()), id: \.element.id) { i, ride in
                            if i > 0 { Divider().padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal) }
                            RideHistoryRow(ride: ride, units: units, thumbnail: rides.thumbnails[ride.id])
                        }
                    }
                    if stopped.count > visible {
                        Button(L.showMore) { visible += 20 }
                            .buttonStyle(VoltSecondaryButtonStyle())
                            .padding(.top, VoltMetrics.cardGap)
                    }
                case .loaded:
                    VoltCard {
                        VStack(alignment: .leading, spacing: 10) {
                            // RidesScreen's empty history: Ui's route icon, 30 dp, muted.
                            RideGlyph(key: "route", size: 30).foregroundStyle(VoltPalette.muted)
                            Text(L.noRidesYet).font(VoltType.scooterName.font).foregroundStyle(VoltPalette.text)
                        }
                    }
                default:
                    EmptyView()
                }
            }
        }
        .accessibilityIdentifier("all-rides")
        // RidesScreen.refresh (:372-385): the live card, the record card and its Connect fade while the page glides (C11).
        .voltReveals([rides.active != nil, rides.recording, ready])
        // RidesScreen.loadThumbnails(shown): the shown rows' outlines, when the list or Show more changes them.
        .onChange(of: shownIDs, initial: true) { _, ids in rides.loadThumbnails(ids) }
        .onAppear {
            rides.loadRecent()
            #if DEBUG
            if RenderRides.openComparison {
                RenderRides.openComparison = false
                let ids = rides.comparisonChoice
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    comparing = ids
                }
            }
            #endif
        }
        .sheet(isPresented: $choosing) {
            CompareChooser(rides: stopped, units: units, picked: rides.comparisonChoice.filter { id in stopped.contains { $0.id == id } }) { picked in
                rides.comparisonChoice = picked
                comparing = picked
            }
        }
        // A full page over Rides, as Android's show(comparison, PAGE) (RidesScreen.java:2451-2453).
        .fullScreenCover(item: Binding(get: { ComparisonPair(comparing, in: stopped) }, set: { if $0 == nil { comparing = nil } })) { pair in
            ComparisonSheet(a: pair.a, b: pair.b, units: units)
        }
        .onChange(of: stopped.map(\.id)) { _, ids in
            if let chosen = comparing, !chosen.allSatisfy(ids.contains) { comparing = nil }
        }
    }

    /// RidesScreen.compareRow and updateComparisonActions: "n/2" until two rides are saved (still tappable, to say why),
    /// "2 selected" once two are chosen, nothing while the list loads.
    private func compareRow(_ stopped: [RideStore.Summary]) -> some View {
        let loaded = rides.history == .loaded
        let possible = stopped.count >= 2
        let chosen = rides.comparisonChoice.filter { id in stopped.contains { $0.id == id } }
        let value: String = !loaded ? "" : !possible ? "\(stopped.count)/2" : chosen.count == 2 ? L.compareTwoSelectedValue : ""
        return Button {
            guard loaded else { return }
            if !possible { rides.notify(L.compareNeedsTwo); return }
            choosing = true
        } label: {
            HStack(spacing: VoltMetrics.rowIconGap) {
                // The words get the row's width at the accessibility sizes, so no word breaks.
                // navRow("compare"): RidesScreen's glyph square, 34 dp, its 18 dp glyph in the accent.
                if !typeSize.isAccessibilitySize { RideGlyphSquare(key: "compare") }
                Text(L.compareTwo).font(VoltType.body.font)
                    .foregroundStyle(loaded && possible ? VoltPalette.text : VoltPalette.muted)
                Spacer(minLength: 8)
                if !value.isEmpty { Text(value).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted) }
                Image(systemName: "chevron.right").voltSymbol(13, weight: .semibold).foregroundStyle(VoltPalette.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, VoltMetrics.rowPaddingVertical)
            .frame(minHeight: VoltMetrics.rowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityLabel(!loaded ? L.compareTwo : !possible ? L.compareTwoSavedCount(stopped.count)
                            : chosen.count == 2 ? L.compareTwoSelected : L.compareTwo)
        .accessibilityIdentifier("ride-compare-row")
    }

    private func countText(_ saved: Int) -> String {
        if rides.storageFailed { return L.rideStorageUnavailable }
        switch rides.history {
        case .loading: return ""
        case .unreadable: return L.ridesUnreadable
        case .loaded: return RideHistoryText.historyCount(saved, storedBytes: rides.storedBytes)
        }
    }

    /// The rows shown (twenty at a time), once the list is read.
    private var shownIDs: [String] { rides.history == .loaded ? rides.rides.prefix(visible).map(\.id) : [] }
}

/// The pages that open over a Ride readings panel (the comparison sheet), in order (RidesScreen.coveredByPage, #987): a
/// panel that appeared under one is covered while it's open, so it cancels its temperature read and drops a late result;
/// one that appeared inside it (a ride's details from View first) isn't. Main thread only.
final class RideChartCover: ObservableObject {
    static let shared = RideChartCover()
    /// How many such pages are open now.
    @Published private(set) var depth = 0
    func opened() { depth += 1 }
    func closed() { depth = max(0, depth - 1) }
    /// A panel that appeared at `own` depth is covered at `depth`.
    static func covered(depth: Int, own: Int) -> Bool { depth > own }
}

struct ComparisonPair: Identifiable {
    let a, b: RideStore.Summary
    var id: String { a.id + "|" + b.id }
    /// The two rides by id from the saved list as it is now; nil unless both are still saved.
    init?(_ ids: [String]?, in saved: [RideStore.Summary]) {
        guard let ids, ids.count == 2,
              let a = saved.first(where: { $0.id == ids[0] }), let b = saved.first(where: { $0.id == ids[1] }) else { return nil }
        self.a = a; self.b = b
    }
}

/// RidesScreen.historyRow on a phone: the route thumbnail, the name and start, then the distance and duration; it
/// opens the ride.
struct RideHistoryRow: View {
    let ride: RideStore.Summary
    let units: String
    /// The ride's route outline: nil while it loads, empty for no route (the placeholder glyph either way).
    var thumbnail: [Float]? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let words = RideHistoryText.historyRow(ride, units: units,
                                               longDate: RideFormat.longDate(ride.startWallMs, use24: RideFormat.uses24Hour()))
        NavigationLink(value: Route.rideDetail(ride.id)) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
            HStack(alignment: .center, spacing: CGFloat(RouteThumbnail.wordsGap)) {
                RouteThumbView(route: thumbnail)
                layout {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(words.name).font(VoltType.body.font).foregroundStyle(VoltPalette.text).lineLimit(1)
                        Text(RideFormat.shortDate(ride.startWallMs, use24: RideFormat.uses24Hour()))
                            .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
                        Text(words.distance).font(VoltType.rowValue.weight(ride.distanceKm == nil ? .regular : .bold).font)
                            .foregroundStyle(ride.distanceKm == nil ? VoltPalette.muted : VoltPalette.text)
                        Text(words.duration).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                    }
                }
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, 10)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words.spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("ride-row-\(ride.id)")
    }
}

/// chooseComparison: pick exactly two saved rides; once two are ticked the rest grey out. The choice is kept.
struct CompareChooser: View {
    let rides: [RideStore.Summary]
    let units: String
    @State var picked: [String]
    let compare: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss

    init(rides: [RideStore.Summary], units: String, picked: [String], compare: @escaping ([String]) -> Void) {
        self.rides = rides; self.units = units; self.compare = compare
        _picked = State(initialValue: picked)
    }

    var body: some View {
        // RidesScreen.chooseComparison (C22): Android's dialog as Volt's dialog sheet: "Compare two rides" (20 sp bold)
        // with the n/2 pill at its end, the ride boxes, and Cancel / Compare at the foot (Compare only with two ticked).
        // The dialog's list scrolls between its title and its buttons: Cancel / Compare stay in view however many rides
        // are saved (pinsFooter; #1061 r1).
        VoltSheet(title: L.compareTitle, roundClose: false, accessory: AnyView(count), pinsFooter: true) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rides, id: \.id) { ride in
                    let on = picked.contains(ride.id)
                    let enabled = on || picked.count < 2
                    Button {
                        if on { picked.removeAll { $0 == ride.id } } else if picked.count < 2 { picked.append(ride.id) }
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: on ? "checkmark.square.fill" : "square")
                                .voltSymbol(20).foregroundStyle(on ? VoltPalette.accent : VoltPalette.muted)
                            Text(RideHistoryText.name(ride) + " · " + RideFormat.shortDate(ride.startWallMs, use24: RideFormat.uses24Hour())
                                 + " · " + RideHistoryText.distance(ride.distanceKm, units: units))
                                .font(VoltType.rowValue.font).foregroundStyle(enabled ? VoltPalette.text : VoltPalette.muted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 10)
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.voltRow)
                    .disabled(!enabled)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        } bottom: {
            VoltDialogButtons(negative: (L.cancel, "compare-cancel", { dismiss() }),
                              positive: (L.compareAction, "compare-go", { dismiss(); compare(picked) }),
                              positiveEnabled: CompareChoice.ready(picked))
        }
    }

    /// The n/2 pill (RidesScreen's pill in the accent).
    private var count: some View {
        Text("\(picked.count)/2").font(VoltType.pill.font).foregroundStyle(VoltPalette.accentText)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill(VoltPalette.accent.opacity(0.14)))
            .accessibilityLabel(L.compareChosenCount(picked.count))
    }
}

/// chooseComparison's Compare: enabled with exactly two rides ticked (sync's BUTTON_POSITIVE.setEnabled).
enum CompareChoice {
    static func ready(_ picked: [String]) -> Bool { picked.count == 2 }
}

/// showComparison: a full page (Android's PAGE dialog, RidesScreen.java:2451-2453) whose title ("2 rides" over "Compare":
/// titleView) stays put above the scrolling rows and whose Done sits at its foot. The rows: the two rides' names and
/// dates, then Android's lines (label : first : second at 1.2 : 1 : 1), the second ride's values muted; a line with a
/// reason says it on tap. Once both rides' phone recordings are read, GPS distance and the estimated ascent and descent
/// follow (left out if a recording can't be read). Under them View first and View second open each ride's details (its
/// route map) over the comparison, as Android's showDetails does over its window; Back returns to the comparison.
struct ComparisonSheet: View {
    let a, b: RideStore.Summary
    let units: String
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 0
    /// The GPS lines, once both recordings are read (PhoneRouteText.comparison); nil until then or after a failed read.
    @State private var phoneLines: [RideHistoryText.CompareLine]?
    @State private var phoneAsked = false
    /// The foot's Done row (its height with its padding) while the comparison's own page shows: the messages and the Undo
    /// bar sit above it there, never over Done (#1077 F03); a ride's details pushed over it have no foot, so they drop.
    @State private var footHeight: CGFloat = 0
    @State private var rootShown = true

    var body: some View {
        let lines = RideHistoryText.comparison(a, b, units: units) + (phoneLines ?? [])
        let stacked = Self.stacks(lines, names: [RideHistoryText.name(a), RideHistoryText.name(b)],
                                  width: width > 0 ? width - 2 * VoltMetrics.pageSide : 0, typeSize)
        return NavigationStack {
            VStack(spacing: 0) {
                heading
                ScrollView {
                    rows(lines, stacked: stacked)
                }
                VoltDialogButtons(positive: (title: L.commonDone, id: "ride-compare-done", action: { dismiss() }))
                    .padding(.horizontal, VoltMetrics.pageSide - 8).padding(.bottom, 4)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footHeight = $0 }
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .onAppear { rootShown = true }
            .onDisappear { rootShown = false }
            // VoiceOver's escape (two-finger Z) closes the page as Done does, as VoltSheet's (#1077 F01); on a ride's
            // details pushed over it, the stack's own Back takes it.
            .accessibilityAction(.escape) { dismiss() }
            // The comparison's own page has no bar (its title and Done are Android's); a ride's details pushed from View
            // first or View second bring their own, with Back.
            .toolbar(.hidden, for: .navigationBar)
        }
        // On the stack, not its root page, so a ride's details pushed from View first or View second show the messages
        // and the Undo bar too (#889 r1 F03).
        .overlay(alignment: .bottom) { RideOverlay().padding(.bottom, ComparisonSheet.overlayLift(rootShown: rootShown, foot: footHeight)) }
        // A Ride readings panel it covers cancels its temperature read (#987: RidesScreen.chartsCovered).
        .onAppear { RideChartCover.shared.opened(); loadPhoneLines() }
        .onDisappear { RideChartCover.shared.closed() }
        .accessibilityIdentifier("ride-compare")
    }

    /// How far the bottom overlay sits up: over the comparison's own page, above its foot's Done row; on a ride's details
    /// pushed over it, at the foot as on any page.
    static func overlayLift(rootShown: Bool, foot: CGFloat) -> CGFloat { rootShown ? foot : 0 }

    /// titleView(rides_compare_sheet_rides, rides_compare_sheet_title): its box 20 / 18 / 20 / 8; the overline 13 pt muted
    /// on one line, 4 above the heading; the heading 24 pt bold on at most two. It doesn't scroll.
    private var heading: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L.compareSheetRides).font(Self.overline.font).foregroundStyle(VoltPalette.muted)
                .lineLimit(1).truncationMode(.tail)
            Text(L.compareSheetTitle).font(VoltType.pageTitle.font).foregroundStyle(VoltPalette.text)
                .lineLimit(2).truncationMode(.tail)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 8)
    }
    /// titleView's overline (RidesScreen.java:2550: 13 sp, regular).
    static let overline = VoltTypeSpec(.regular, 13, .footnote)

    private func rows(_ lines: [RideHistoryText.CompareLine], stacked: Bool) -> some View {
        VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
            // The rides' names over their columns; when the rows stack, the names do too.
            if stacked {
                VStack(alignment: .leading, spacing: 8) { name(a, leading: true); name(b, leading: true) }
                    .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            } else {
                // Android's names row: a 1.2 spacer, then each name at 1 with 6 at its start.
                CompareColumns(alignment: .top) {
                    Color.clear.frame(height: 0)
                    name(a).padding(.leading, CompareColumns.valueLead)
                    name(b).padding(.leading, CompareColumns.valueLead)
                }
                .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            }
            SettingsGroup {
                ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                    if i > 0 { Divider().padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal) }
                    CompareLineRow(line: line, stacked: stacked) { reason in model.rides.notify(reason) }
                }
            }
            viewButtons(stacked: typeSize.isAccessibilitySize)
        }
        .padding(.horizontal, VoltMetrics.pageSide)
        .padding(.top, 4)
        .background(GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in width = w } })
        .padding(.bottom, 20)
    }

    /// RidesScreen.showComparison's phoneLoader: both recordings once, then the three GPS lines after the others.
    private func loadPhoneLines() {
        guard !phoneAsked else { return }
        phoneAsked = true
        let units = units
        model.rides.loadComparisonTracks(a.id, b.id) { tracks in
            guard let tracks else { return }
            VoltMotion.animate(reduce: reduceMotion) { phoneLines = PhoneRouteText.comparison(tracks.0, tracks.1, units: units) }
        }
    }

    /// One layout for every line: three columns while each word of every title, value and name fits its column at this
    /// text size (Volt's own size included), else each line stacked, so no word ever breaks.
    static func stacks(_ lines: [RideHistoryText.CompareLine], names: [String], width: CGFloat, _ size: DynamicTypeSize) -> Bool {
        if size.isAccessibilitySize { return true }
        guard width > 0 else { return false }
        // The columns at 1.2 : 1 : 1 (CompareColumns), each value's after its 6 pt lead; a word needs some room to spare.
        let columns = CompareColumns.widths(width - 2 * VoltMetrics.groupCardPaddingHorizontal)
        let label = columns[0], value = columns[1] - CompareColumns.valueLead
        let plain = VoltType.rowValue.uiFont(size), bold = VoltType.rowValue.weight(.bold).uiFont(size)
        func fits(_ text: String, _ font: UIFont, _ column: CGFloat) -> Bool {
            text.split(separator: " ").allSatisfy { (String($0) as NSString).size(withAttributes: [.font: font]).width <= column * 0.88 }
        }
        for line in lines where !fits(line.title, plain, label) || !fits(line.first, bold, value) || !fits(line.second, bold, value) {
            return true
        }
        return !names.allSatisfy { fits($0, bold, value) }
    }

    /// RidesScreen.showComparison's pair: View first and View second (their spoken words name the ride: "View route of
    /// <name>"), side by side, stacked at the largest text sizes.
    struct ViewButton: Equatable { let id: String; let label: String; let spoken: String; let identifier: String }
    static func viewButtons(_ a: RideStore.Summary, _ b: RideStore.Summary) -> [ViewButton] {
        [ViewButton(id: a.id, label: L.compareViewFirst, spoken: L.compareViewRouteOf(RideHistoryText.name(a)), identifier: "ride-compare-view-first"),
         ViewButton(id: b.id, label: L.compareViewSecond, spoken: L.compareViewRouteOf(RideHistoryText.name(b)), identifier: "ride-compare-view-second")]
    }

    @ViewBuilder private func viewButtons(stacked: Bool) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            ForEach(Self.viewButtons(a, b), id: \.id) { button in
                NavigationLink { RideDetailView(id: button.id) } label: {
                    Text(button.label).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
                }
                .buttonStyle(VoltSecondaryButtonStyle())
                .accessibilityLabel(button.spoken)
                .accessibilityIdentifier(button.identifier)
            }
        }
    }

    private func name(_ s: RideStore.Summary, leading: Bool = false) -> some View {
        VStack(alignment: leading ? .leading : .trailing, spacing: 2) {
            Text(RideHistoryText.name(s)).font(VoltType.rowValue.weight(.bold).font).foregroundStyle(VoltPalette.text)
                .lineLimit(leading ? nil : 2).multilineTextAlignment(leading ? .leading : .trailing)
            Text(RideFormat.monthDay(s.startWallMs)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
        }
        .frame(maxWidth: .infinity, alignment: leading ? .leading : .trailing)
    }
}

private struct CompareLineRow: View {
    let line: RideHistoryText.CompareLine
    let stacked: Bool
    let tap: (String) -> Void

    var body: some View {
        let notMeasured = RideHistoryText.notMeasured
        let content = Group {
            if stacked {
                VStack(alignment: .leading, spacing: 4) {
                    Text(line.title).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.text)
                    Text(line.first).font(VoltType.rowValue.weight(.bold).font)
                        .foregroundStyle(line.first == "—" || line.first == notMeasured ? VoltPalette.muted : VoltPalette.text)
                    Text(line.second).font(VoltType.rowValue.weight(.bold).font).foregroundStyle(VoltPalette.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                // compareLine's row: the label at 1.2, each value at 1 after a 6 pt lead (RidesScreen.java:2477).
                CompareColumns(alignment: .center) {
                    Text(line.title).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(line.first).font(VoltType.rowValue.weight(.bold).font)
                        .foregroundStyle(line.first == "—" ? VoltPalette.muted : VoltPalette.text)
                        .multilineTextAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.leading, CompareColumns.valueLead)
                    Text(line.second).font(VoltType.rowValue.weight(.bold).font).foregroundStyle(VoltPalette.muted)
                        .multilineTextAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.leading, CompareColumns.valueLead)
                }
            }
        }
        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.spoken)
        if let reason = line.reason {
            Button { tap(reason) } label: { content }.buttonStyle(.voltRow)
        } else {
            content
        }
    }
}

/// RidesScreen.showComparison's LinearLayouts by weight: the names row (a 1.2 spacer, then the two names) and each
/// compareLine (the label at 1.2, the values at 1 and 1, RidesScreen.java:2420, :2477). The whole width is shared by
/// weight; each column takes its own height there, and the row is as tall as the tallest.
struct CompareColumns: Layout {
    static let weights: [CGFloat] = [1.2, 1, 1]
    /// A value's or a name's lead inside its column (setPadding(dp(6), 0, 0, 0)).
    static let valueLead: CGFloat = 6
    var alignment: VerticalAlignment = .center

    /// The three columns' widths in `total`, by weight.
    static func widths(_ total: CGFloat) -> [CGFloat] {
        let sum = weights.reduce(0, +)
        return weights.map { max(0, total) * $0 / sum }
    }

    private func widths(_ proposal: ProposedViewSize, _ subviews: Subviews) -> [CGFloat] {
        if let width = proposal.width, width.isFinite { return Self.widths(width) }
        // No width offered (an ideal size): the widest column's own width at its weight.
        let sum = Self.weights.reduce(0, +)
        var total: CGFloat = 0
        for (v, weight) in zip(subviews, Self.weights) { total = max(total, v.sizeThatFits(.unspecified).width * sum / weight) }
        return Self.widths(total)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let columns = widths(proposal, subviews)
        var height: CGFloat = 0
        for (v, width) in zip(subviews, columns) { height = max(height, v.sizeThatFits(ProposedViewSize(width: width, height: nil)).height) }
        return CGSize(width: columns.reduce(0, +), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = Self.widths(bounds.width)
        var x = bounds.minX
        for (v, width) in zip(subviews, columns) {
            let height = v.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            let y = alignment == .top ? bounds.minY : bounds.midY - height / 2
            v.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: height))
            x += width
        }
    }
}
