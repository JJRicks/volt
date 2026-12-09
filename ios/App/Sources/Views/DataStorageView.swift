// Data & history (Android's HubPages.DATA_STORAGE, MoreScreen.dataHistory), opened from the Data page's storage row:
// Live Stats detail (comfortable or dense), the readings history switch, the local storage card (used of 50 MiB, a bar,
// each tier's saved samples and how long it keeps them, the storage state), and clearing one scooter's history or all.
// Ride auto-save isn't here: as on Android (MoreScreen.autoSaveGroup, under Connection & background), it sits with the
// recording settings (RecordingSettingsView's RideAutoSaveSection).
import SwiftUI
import VoltKit

struct DataStorageView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("stats_density") private var density = "comfortable"
    @State private var storage: TelemetryHistory.Storage?
    @State private var confirmAll: Bool?
    @State private var note: String?
    /// MoreScreen.refreshHistoryStorage: asked again at most every 10 s while the page shows, so the card follows a
    /// recording connection (#738 r1 F06), never while an answer is pending.
    @State private var gate = HistoryRefreshGate(intervalMs: HistoryRefreshGate.storageCardMs)
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VoltPage(title: L.dataStorageTitle) {
            UnitsField(title: L.statsDetail, options: [(L.statsComfortable, "comfortable"), (L.statsDense, "dense")], selection: $density)
            SettingsLabel(text: L.historyHeading)
            SettingsGroup {
                SettingsToggleRow(title: L.historySave, subtitle: historyOn ? L.historyWhileConnected : L.historyOffKept, isOn: historySwitch)
            }
            storageCard
            SettingsGroup {
                dangerRow(L.historyClearScooter, "history-clear-scooter") { askClear(all: false) }
                SettingsDivider()
                dangerRow(L.historyClearAll, "history-clear-all") { askClear(all: true) }
            }
            if let note {
                Text(note).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted).accessibilityIdentifier("history-note")
            }
        }
        .onAppear(perform: refresh)
        .onReceive(tick) { _ in refresh() }
        // Data's page: straight home from here starts Live Stats' clock, as Android's leaving() does for data.storage.
        .dataAwayClock(model.settings) {
            DataChoices.expireSection(model.settings, retainActive: true)
            DataChoices.markActive(model.settings)
        }
        #if DEBUG
        .renderAsk("data-storage-clear", after: 2) { askClear(all: false) }
        #endif
        .alert(L.historyClearTitle, isPresented: Binding(get: { confirmAll != nil }, set: { if !$0 { confirmAll = nil } }), presenting: confirmAll) { all in
            Button(L.cancel, role: .cancel) {}
            Button(L.historyClear, role: .destructive) { clear(all: all) }
        } message: { all in
            Text(all ? L.historyClearAllBody : L.historyClearOneBody(model.activeScooter.map { model.displayName($0) } ?? ""))
        }
    }

    private var historyOn: Bool { Prefs(UserDefaultsPrefStorage(model.settings)).get(PrefsRegistry.App.historyEnabled) ?? true }
    private var historySwitch: Binding<Bool> {
        Binding(get: { historyOn }, set: { Prefs(UserDefaultsPrefStorage(model.settings)).set(PrefsRegistry.App.historyEnabled, $0); model.objectWillChange.send() })
    }

    private var storageCard: some View {
        VoltCard(padding: VoltMetrics.cardPadding) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(L.historyLocalStorage).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted)
                    Spacer(minLength: 8)
                    Text(storage.map { L.historyUsed(Self.mib($0.bytes, 1), Self.mib($0.limitBytes, 0)) } ?? L.historyChecking)
                        // MoreScreen: ui.text(…, 17, true).
                        .font(VoltTypeSpec(.bold, 17, .headline).font)
                        .foregroundStyle(VoltPalette.text)
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("history-used")
                }
                usageBar.padding(.top, 12).padding(.bottom, 6)
                tier(L.historyDetailed, storage?.detailedRows, L.history7Days, first: true)
                tier(L.historyMinutes, storage?.minuteRows, L.history30Days, first: false)
                tier(L.historyDaily, storage?.dailyRows, L.history2Years, first: false)
                if let status = storage?.status {
                    Text(L.historyStatus(status)).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                }
            }
        }
    }

    /// A visible sliver shows that something is stored even when it rounds to nothing (Android's 2%).
    private var usageBar: some View {
        let used = storage.map { $0.limitBytes <= 0 ? 0 : min(1, max(0, Double($0.bytes) / Double($0.limitBytes))) } ?? 0
        let share = (storage?.bytes ?? 0) > 0 ? max(used, 0.02) : used
        return GeometryReader { g in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4).fill(VoltPalette.raised)
                RoundedRectangle(cornerRadius: 4).fill(VoltPalette.accent).frame(width: g.size.width * share)
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    private func tier(_ name: String, _ rows: Int64?, _ span: String, first: Bool) -> some View {
        VStack(spacing: 0) {
            if !first { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
            // The span beside the name while both fit, else under it (MainActivity.SettingLine's rule), so no word breaks.
            ViewThatFits(in: .horizontal) {
                // One-line words here: WholeWordText under fixedSize would measure one word per line.
                HStack(alignment: .firstTextBaseline) {
                    tierWords(name, rows, oneLine: true).fixedSize()
                    Spacer(minLength: 8)
                    Text(L.historyUpTo(span)).font(VoltType.rowValue.weight(.bold).font).foregroundStyle(VoltPalette.text).lineLimit(1).fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    tierWords(name, rows, oneLine: false)
                    WholeWordText(text: L.historyUpTo(span)).font(VoltType.rowValue.weight(.bold).font).foregroundStyle(VoltPalette.text)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 8)
            .accessibilityElement(children: .combine)
        }
    }

    private func tierWords(_ name: String, _ rows: Int64?, oneLine: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            tierLine(name, oneLine).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted)
            if let rows { tierLine(L.historySamplesSaved(rows), oneLine).font(VoltType.caption.font).foregroundStyle(VoltPalette.staleSmall) }
        }
    }

    @ViewBuilder private func tierLine(_ text: String, _ oneLine: Bool) -> some View {
        if oneLine { Text(text).lineLimit(1) } else { WholeWordText(text: text) }
    }

    /// MoreScreen.dangerRow: the action's name in red.
    private func dangerRow(_ title: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(VoltType.body.font)
                .foregroundStyle(VoltPalette.accentText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                .padding(.vertical, VoltMetrics.rowPaddingVertical)
                .frame(minHeight: VoltMetrics.rowMinHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityIdentifier(id)
    }

    /// MoreScreen.mib: the stored size as Data's link shows it, "0.1 MiB".
    static func shownMib(_ bytes: Int64) -> String {
        TextCatalog.string("fmt_quantity", mib(bytes, 1), TextCatalog.string("more_unit_mib"))
    }

    /// Fmt.decimal(Locale.US, bytes / 1 MiB, digits).
    static func mib(_ bytes: Int64, _ digits: Int) -> String {
        String(format: "%.\(digits)f", locale: Locale(identifier: "en_US"), Double(bytes) / 1_048_576.0)
    }

    private func refresh() {
        guard gate.ask(nowMs: Int64(ProcessInfo.processInfo.systemUptime * 1000)) else { return }
        model.history.storage { storage = $0; gate.answered() }
    }

    private func askClear(all: Bool) {
        if !all && model.activeScooter == nil { note = L.historyChooseScooter; return }
        confirmAll = all
    }

    private func clear(all: Bool) {
        model.clearHistory(all ? nil : model.activeScooter?.id.uuidString) {
            note = L.historyCleared
            gate.reset()
            refresh()
        }
    }
}
