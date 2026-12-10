// Battery & charging's Range estimate row and its Range source sheet (MainActivity's range_algorithm ControlRow and
// RangeSourceSheet): the row always shows, in the card under HISTORY, with the scooter's choice as its value; a tap opens
// the choice between the scooter's estimate and Volt's learned one. The choice is local (AppModel+RangeSource): it never
// writes the scooter's range mode. What a tap does and what each line says are VoltKit's RangeSourceSheet.

import SwiftUI
import VoltKit

/// The Range estimate row (ControlRow.refresh's range_algorithm case): "Scooter" or "Volt (learned)", muted with no
/// saved scooter, where a tap says to choose one first.
struct RangeEstimateRow: View {
    @EnvironmentObject private var model: AppModel
    @State private var choosing = false

    var body: some View {
        let editable = model.activeScooter != nil
        let value = editable && model.usesLearnedRange ? L.rangeRowLearned : L.rangeRowScooter
        Button {
            // MainActivity.showRangeSource: no scooter, no sheet.
            if editable { choosing = true } else { model.rides.notify(L.alertChooseScooter) }
        } label: {
            ScheduleRowLayout(symbol: "map", title: L.rangeRow, muted: !editable) {
                Text(value).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted)
                Image(systemName: "chevron.right").voltSymbol(13, weight: .semibold).foregroundStyle(VoltPalette.muted)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.voltRow)
        .accessibilityLabel(L.rangeRowDescription(value))
        .accessibilityIdentifier("scooter-range-estimate")
        // The Range estimate control's search result lands here (its feature key, range_algorithm).
        .searchAnchor("range_algorithm")
        .sheet(isPresented: $choosing) { RangeSourceSheetView().voltPageRows() }
        #if DEBUG
        .background { if RangeSourceRenders.scrollsToRow { RenderScrollIntoSight() } }
        .onAppear { if RangeSourceRenders.opensSheet { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { choosing = true } } }
        #endif
    }
}

/// MainActivity.RangeSourceSheet: the two estimates as radio rows, and a status line under them (checking saved rides,
/// the learned summary, why Volt's can't be used yet). The estimate is read when the sheet opens and again whenever the
/// rides change.
struct RangeSourceSheetView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @State private var reads = RangeSourceReads()
    @State private var result: LearnedRangeEstimate.Result?
    @State private var explaining: Explanation?
    @State private var tapped = 0
    /// The scooter the sheet opened for: another one becoming active closes it.
    @State private var profile: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    enum Explanation: String, Identifiable { case intro, more; var id: String { rawValue } }

    private var pending: Bool { reads.pending }

    var body: some View {
        let learned = model.usesLearnedRange
        let simulating = model.connection?.isSimulated == true
        let message = RangeSourceSheet.status(learned: learned, simulating: simulating, pending: pending, status: result?.status) {
            result.map { RangeSourceSheet.summary($0, batteryPercent: batteryPercent, units: units) } ?? ""
        }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VoltCard(padding: 0) {
                        VStack(spacing: 0) {
                            option(0, learned: learned, simulating: simulating)
                            Rectangle().fill(VoltPalette.outline).frame(height: 1)
                            option(1, learned: learned, simulating: simulating)
                        }
                        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                        .padding(.vertical, VoltMetrics.groupCardPaddingVertical)
                    }
                    if !message.isEmpty {
                        HStack(alignment: .center, spacing: 10) {
                            if pending { ProgressView().controlSize(.small) }
                            Text(message)
                                .font(VoltType.caption.font)
                                .foregroundStyle(VoltPalette.muted)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("range-learning-status")
                        }
                        .padding(.horizontal, 4)
                        .padding(.top, 14)
                    }
                }
                .padding(.horizontal, VoltMetrics.pageSide)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .navigationTitle(L.rangeTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L.done) { dismiss() } } }
        }
        // Accessibility sizes open the whole sheet: at half height the options' second row is cut.
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .voltSensoryFeedback(.selection, trigger: tapped)
        .accessibilityIdentifier("range-source-sheet")
        .onAppear {
            profile = model.activeScooter?.id.uuidString
            request()
        }
        // Rides recorded, removed or restored while it's open: read the estimate again (refresh's revision check). While
        // a read runs, request() waits; the answer then sees the revision moved and reads again.
        .onChange(of: model.learnedRangeRevision) { _, _ in request() }
        .onChange(of: model.activeScooter?.id.uuidString) { _, now in if now != profile { dismiss() } }
        .sheet(item: $explaining) { RangeExplanationSheet(kind: $0) }
    }

    /// The last battery reading (RangeSourceSheet.learnedSummary's displayReadings' battery_percent).
    private var batteryPercent: Double? {
        model.connection?.readings.batteryPercent.map(Double.init)
    }

    @ViewBuilder private func option(_ index: Int, learned: Bool, simulating: Bool) -> some View {
        let o = RangeSourceSheet.option(index, learned: learned, simulating: simulating, pending: pending, status: result?.status)
        let name = index == 1 ? L.rangeVolt : L.rangeScooter
        Button { choose(index == 1) } label: {
            HStack(spacing: 14) {
                Text(name)
                    .font((o.selected ? VoltType.body.weight(.semibold) : VoltType.body).font)
                    .foregroundStyle(o.unavailable ? VoltPalette.muted : VoltPalette.text)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SetupRadio(on: o.selected).opacity(o.unavailable ? 0.45 : 1)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 12)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityLabel(name)
        .accessibilityValue(o.state)
        .accessibilityAddTraits(o.selected ? [.isSelected] : [])
        .accessibilityIdentifier(index == 1 ? "range-source-volt" : "range-source-scooter")
    }

    private func choose(_ learned: Bool) {
        guard model.activeScooter?.id.uuidString == profile else { dismiss(); return }
        tapped += 1
        let simulating = model.connection?.isSimulated == true
        if learned && !simulating && reads.answered != model.learnedRangeRevision { request() }
        switch RangeSourceSheet.choose(learned: learned, simulating: simulating, pending: pending, status: result?.status,
                                       followsRidingMode: model.followsRidingMode, introSeen: model.rangeIntroSeen) {
        case .exitSimulation: model.rides.notify(L.rangeExitSimulation)
        case .checking: model.rides.notify(L.rangeChecking)
        // Retry reads the rides again rather than answering from the kept result (#750 r1 F05).
        case .retry: request(fresh: true)
        case .moreRides: explaining = .more
        case .apply(let on, let follow, let intro):
            model.useLearnedRange(on)
            // An explicit scooter choice means following the drive mode (the stored choice; Android's follower).
            if follow { model.followRidingMode(true) }
            if intro {
                model.rangeIntroSeen = true
                explaining = .intro
            }
        }
    }

    /// RangeSourceSheet.request: one read at a time; a late answer for an older request or another scooter is dropped,
    /// and an answer that read rides since changed is replaced by another read.
    private func request(fresh: Bool = false) {
        guard model.activeScooter?.id.uuidString == profile,
              let id = reads.begin(revision: model.learnedRangeRevision) else { return }
        result = nil
        model.requestLearnedRange(fresh: fresh) { next in
            guard model.activeScooter?.id.uuidString == profile, reads.finish(id) else { return }
            if reads.answered != model.learnedRangeRevision { request(); return }
            result = next
        }
    }
}

/// The sheet's reads of the estimate: one at a time, a late answer for an older read dropped, and `answered` the ride
/// history revision the shown answer read (taken when the read started, so rides changing while it ran show as a moved
/// revision rather than being hidden behind the old answer).
struct RangeSourceReads {
    private(set) var pending = false
    private(set) var answered = -1
    private var asked = -1
    private var id = 0

    /// A new read of `revision`, or nil while one runs.
    mutating func begin(revision: Int) -> Int? {
        guard !pending else { return nil }
        pending = true
        asked = revision
        id += 1
        return id
    }

    /// The answer to read `id` came: false (drop it) for an older read.
    mutating func finish(_ id: Int) -> Bool {
        guard pending, id == self.id else { return false }
        pending = false
        answered = asked
        return true
    }
}

/// RangeSourceSheet.showExplanation: "Volt's estimate" the first time it's chosen, "More rides needed" when it can't be yet.
private struct RangeExplanationSheet: View {
    let kind: RangeSourceSheetView.Explanation
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                            .voltSymbol(22)
                            .foregroundStyle(VoltPalette.accentText)
                            .frame(width: 26, height: 26)
                            .accessibilityHidden(true)
                        Text(kind == .intro ? L.rangeIntroBody : L.rangeMoreBody)
                            .font(VoltType.body.font)
                            .foregroundStyle(VoltPalette.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(VoltPalette.accent.opacity(0.12)))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(VoltPalette.accent.opacity(0.2), lineWidth: 1))
                    Button { dismiss() } label: {
                        Text(L.rangeGotIt)
                            .font(VoltType.button.font)
                            .frame(maxWidth: .infinity, minHeight: VoltMetrics.minTap)
                            .background(Capsule().fill(VoltPalette.accent))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.voltPill(onAccent: true))
                    .accessibilityIdentifier("range-intro-done")
                }
                .padding(.horizontal, VoltMetrics.pageSide)
                .padding(.top, 8)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .navigationTitle(kind == .intro ? L.rangeIntroTitle : L.rangeMoreTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L.done) { dismiss() } } }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium])
        .accessibilityIdentifier(kind == .intro ? "range-learned-intro" : "range-more-rides")
    }
}

#if DEBUG
/// Renders (-voltRender range-row, range-row-learned, range-source, range-source-learned, home-range-learned): a saved
/// scooter answered by the simulated one, with three synthetic recorded rides in a temporary folder so Volt's estimate
/// is learned, on Battery & charging (the row scrolled into sight, or its sheet open) or Home.
enum RangeSourceRenders {
    static let scenes = ["range-row", "range-row-learned", "range-source", "range-source-learned", "home-range-learned"]
    static let ridesRoot = FileManager.default.temporaryDirectory.appendingPathComponent("volt-render-range", isDirectory: true)

    static func prepare(_ screen: String, model: AppModel, router: Router) {
        guard let saved = model.activeScooter, let peripheral = saved.peripheralID else { return }
        seedRides(profile: saved.id.uuidString)
        model.settings.set(screen.hasSuffix("learned") ? RangeSource.learned : RangeSource.scooter, forKey: RangeSource.key(saved.id.uuidString))
        model.makeTransport = { _, scheduler in RenderSimulatedTransport(scheduler: scheduler, peripheral: peripheral) }
        model.connect(saved.id)
        router.path = screen.hasPrefix("home") ? [] : [.battery]
    }

    /// The row scrolls into sight (range-row*); the sheet opens over the page (range-source*).
    static var scrollsToRow: Bool { RenderSetup.current?.screen.hasPrefix("range-") == true }
    static var opensSheet: Bool { RenderSetup.current?.screen.hasPrefix("range-source") == true }

    /// Three recorded rides, each 2 km for 10 battery points: Volt learns 20 km per full battery.
    static func seedRides(profile: String) {
        try? FileManager.default.removeItem(at: ridesRoot.appendingPathComponent("rides"))
        guard let library = try? RideLibrary(directory: ridesRoot.appendingPathComponent("rides"),
                                             heldDirectory: ridesRoot.appendingPathComponent("rides-held")) else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        for i in 0..<3 {
            let wall = now - Int64(3 - i) * 86_400_000
            _ = try? library.start(scooterId: profile, label: "Ride \(i)", wallMs: wall, monoMs: 0)
            for s in 0...600 {
                let ms = Int64(s) * 1000
                try? library.sample(wallMs: wall + ms, monoMs: ms, readings: [
                    ("speed_kmh", RideJournal.Reading(number: 12, text: "12", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("odometer_km", RideJournal.Reading(number: 100 + Double(i) * 2 + Double(s) / 300, text: "", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("battery_percent", RideJournal.Reading(number: 80 - Double(s / 60), text: "", unit: "", sourceCmd: 0x90, updatedMonoMs: ms))])
            }
            _ = try? library.stop(wallMs: wall + 600_000, monoMs: 600_000)
        }
    }
}

/// Renders only: scrolls the page so the view it sits behind is in sight (the page has no scroll reader of its own).
struct RenderScrollIntoSight: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ view: UIView, context: Context) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            var parent = view.superview
            while let p = parent, !(p is UIScrollView) { parent = p.superview }
            guard let scroll = parent as? UIScrollView else { return }
            let frame = view.convert(view.bounds, to: scroll)
            // The row in the middle of the page (scrollRectToVisible took the long page to its foot).
            let top = max(0, min(frame.midY - scroll.bounds.height / 2, scroll.contentSize.height - scroll.bounds.height))
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: top), animated: false)
        }
    }
}
#endif
