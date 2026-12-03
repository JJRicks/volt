// All rides & compare (HubPages.RIDE_RIDES, RidesScreen's ALL mode on a phone): Compare two rides, then History with
// its count and every saved ride (twenty at a time, Show more), each opening the ride's details. The list is the rides
// controller's, read off the main thread with Android's placeholder rows; the recording isn't in it, as on Android.

import SwiftUI
import VoltKit

struct AllRidesView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View { AllRidesContent(rides: model.rides) }
}

private struct AllRidesContent: View {
    @ObservedObject var rides: RideController
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    /// RidesScreen.visibleHistory: twenty, then twenty more with each Show more.
    @State private var visible = 20
    @State private var choosing = false
    @State private var comparing: [RideStore.Summary]?

    var body: some View {
        let stopped = rides.rides
        VoltPage(title: L.allRidesTitle) {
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
                            RideHistoryRow(ride: ride, units: units)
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
                            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                                .voltSymbol(30).foregroundStyle(VoltPalette.muted).accessibilityHidden(true)
                            Text(L.noRidesYet).font(VoltType.scooterName.font).foregroundStyle(VoltPalette.text)
                        }
                    }
                default:
                    EmptyView()
                }
            }
        }
        .accessibilityIdentifier("all-rides")
        .onAppear {
            rides.loadRecent()
            #if DEBUG
            if RenderRides.openComparison {
                RenderRides.openComparison = false
                let ids = rides.comparisonChoice
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    comparing = ids.compactMap { id in rides.rides.first { $0.id == id } }
                }
            }
            #endif
        }
        .sheet(isPresented: $choosing) {
            CompareChooser(rides: stopped, units: units, picked: rides.comparisonChoice.filter { id in stopped.contains { $0.id == id } }) { picked in
                rides.comparisonChoice = picked
                comparing = picked.compactMap { id in stopped.first { $0.id == id } }
            }
        }
        .sheet(item: Binding(get: { comparing.flatMap(ComparisonPair.init) }, set: { if $0 == nil { comparing = nil } })) { pair in
            ComparisonSheet(a: pair.a, b: pair.b, units: units)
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
                Image(systemName: "rectangle.split.2x1")
                    .voltSymbol(18).foregroundStyle(VoltPalette.accent)
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(VoltPalette.raised))
                    .accessibilityHidden(true)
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
        .buttonStyle(.plain)
        .accessibilityLabel(!loaded ? L.compareTwo : !possible ? L.compareTwoSavedCount(stopped.count)
                            : chosen.count == 2 ? L.compareTwoSelected : L.compareTwo)
        .accessibilityIdentifier("ride-compare-row")
    }

    private func countText(_ saved: Int) -> String {
        if rides.storageFailed { return L.rideStorageUnavailable }
        switch rides.history {
        case .loading: return ""
        case .unreadable: return L.ridesUnreadable
        case .loaded: return RideHistoryText.historyCount(saved)
        }
    }
}

private struct ComparisonPair: Identifiable {
    let a, b: RideStore.Summary
    var id: String { a.id + "|" + b.id }
    init?(_ rides: [RideStore.Summary]) {
        guard rides.count == 2 else { return nil }
        a = rides[0]; b = rides[1]
    }
}

/// RidesScreen.historyRow on a phone: the name and start, then the distance and duration; it opens the ride.
struct RideHistoryRow: View {
    let ride: RideStore.Summary
    let units: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let words = RideHistoryText.historyRow(ride, units: units,
                                               longDate: RideFormat.longDate(ride.startWallMs, use24: RideFormat.uses24Hour()))
        NavigationLink(value: Route.rideDetail(ride.id)) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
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
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, 10)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words.spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("ride-row-\(ride.id)")
    }
}

/// chooseComparison: pick exactly two saved rides; once two are ticked the rest grey out. The choice is kept.
private struct CompareChooser: View {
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
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(L.compareTitle).font(VoltType.pageTitle.font).foregroundStyle(VoltPalette.text)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 8)
                        Text("\(picked.count)/2").font(VoltType.pill.font).foregroundStyle(VoltPalette.accentText)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Capsule().fill(VoltPalette.accent.opacity(0.14)))
                            .accessibilityLabel(L.compareChosenCount(picked.count))
                    }
                    .padding(.bottom, 8)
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
                        .buttonStyle(.plain)
                        .disabled(!enabled)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, VoltMetrics.pageSide)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L.compareAction) { dismiss(); compare(picked) }.disabled(picked.count != 2)
                }
            }
        }
    }
}

/// showComparison: the two rides' names and dates, then Android's lines, the second ride's values muted; a line with a
/// reason says it on tap.
struct ComparisonSheet: View {
    let a, b: RideStore.Summary
    let units: String
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L.compareSheetRides).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted)
                        Text(L.compareSheetTitle).font(VoltType.pageTitle.font).foregroundStyle(VoltPalette.text)
                            .accessibilityAddTraits(.isHeader)
                    }
                    HStack(alignment: .top, spacing: 6) {
                        Color.clear.frame(maxWidth: .infinity).layoutPriority(1.2)
                        name(a)
                        name(b)
                    }
                    .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                    SettingsGroup {
                        let lines = RideHistoryText.comparison(a, b, units: units)
                        ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                            if i > 0 { Divider().padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal) }
                            CompareLineRow(line: line) { reason in model.rides.notify(reason) }
                        }
                    }
                }
                .padding(.horizontal, VoltMetrics.pageSide)
                .padding(.bottom, 20)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L.done) { dismiss() } } }
            .overlay(alignment: .bottom) { RideOverlay() }
        }
        .accessibilityIdentifier("ride-compare")
    }

    private func name(_ s: RideStore.Summary) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(RideHistoryText.name(s)).font(VoltType.rowValue.weight(.bold).font).foregroundStyle(VoltPalette.text)
                .lineLimit(2).multilineTextAlignment(.trailing)
            Text(RideFormat.monthDay(s.startWallMs)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private struct CompareLineRow: View {
    let line: RideHistoryText.CompareLine
    let tap: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let notMeasured = RideHistoryText.notMeasured
        let content = Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Text(line.title).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.text)
                    Text(line.first).font(VoltType.rowValue.weight(.bold).font)
                        .foregroundStyle(line.first == "—" || line.first == notMeasured ? VoltPalette.muted : VoltPalette.text)
                    Text(line.second).font(VoltType.rowValue.weight(.bold).font).foregroundStyle(VoltPalette.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .center, spacing: 6) {
                    Text(line.title).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.text)
                        .frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1.2)
                    Text(line.first).font(VoltType.rowValue.weight(.bold).font)
                        .foregroundStyle(line.first == "—" ? VoltPalette.muted : VoltPalette.text)
                        .multilineTextAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
                    Text(line.second).font(VoltType.rowValue.weight(.bold).font).foregroundStyle(VoltPalette.muted)
                        .multilineTextAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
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
            Button { tap(reason) } label: { content }.buttonStyle(.plain)
        } else {
            content
        }
    }
}
