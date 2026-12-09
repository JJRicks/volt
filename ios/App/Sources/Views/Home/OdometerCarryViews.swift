// The odometer carry-over on Home (DashboardScreen.markOdometer, OdometerSonar, showOdometerCarry and
// confirmOdometerUndo): while anything is carried over, a tap on the odometer reading opens the explanation; until the
// rider opens it once, a small orange dot sits just past the number's end, level with its digits, with a sonar ring
// (the still dot with Reduce Motion or while the scooter reports speed). The sheet says what happened, the two numbers,
// that the scooter's own number stays as it is, and Remove (confirmed; only the latest carry-over goes).

import SwiftUI
import VoltKit

/// Ui.orange: the cue's colour.
private let carryOrange = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0xE8 / 255, green: 0xA2 / 255, blue: 0x3A / 255, alpha: 1)
                                                                         : UIColor(red: 0xA8 / 255, green: 0x65 / 255, blue: 0x0F / 255, alpha: 1) })

/// The dot (4 pt radius) and, ringing, a 2 pt ring that grows out of it to three radii and fades, every 1.4 s.
struct OdometerCarryDot: View {
    let ringing: Bool

    var body: some View {
        let dot: CGFloat = 4
        // Only the dot takes room; the ring is drawn over the card around it, so nothing moves as it grows.
        Circle().fill(carryOrange).frame(width: dot * 2, height: dot * 2)
            .overlay {
                if ringing {
                    TimelineView(.animation) { context in
                        let ms = Int64(context.date.timeIntervalSinceReferenceDate * 1000)
                        let p = OdometerAttention.ring(ms)
                        let r = CGFloat(OdometerAttention.ringRadius(dot: Float(dot), reach: Float(dot) * OdometerAttention.ringReach, progress: p))
                        Circle().stroke(carryOrange, lineWidth: 2).frame(width: r * 2, height: r * 2)
                            .opacity(Double(OdometerAttention.ringAlpha(p)))
                    }
                    .frame(width: dot * 2, height: dot * 2)
                }
            }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct OdometerCarrySheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault

    var body: some View {
        let record = model.odometerRecord
        NavigationStack {
            ScrollView {
                if let record, let last = record.last {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(TextCatalog.string("dashboard_odometer_carry_what", OdometerCarrySheet.date(last.wall), text(last.fromKm), text(last.toKm)))
                            .font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(record.carries.count == 1
                             ? TextCatalog.string("dashboard_odometer_carry_includes", text(record.carriedKm), OdometerCarrySheet.date(last.wall))
                             : TextCatalog.string("dashboard_odometer_carry_includes_many", text(record.carriedKm), OdometerCarrySheet.date(last.wall)))
                            .font(VoltType.body.weight(.semibold).font).foregroundStyle(VoltPalette.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 12).padding(.bottom, 6)
                        if record.hasBaseline {
                            row(TextCatalog.string("dashboard_odometer_carry_scooter"), text(record.lastRawKm))
                            row(TextCatalog.string("dashboard_odometer_carry_shown"), text(record.totalKm))
                        }
                        Text(TextCatalog.string("dashboard_odometer_carry_note"))
                            .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 10)
                        Button { confirming = true } label: {
                            Text(TextCatalog.string("dashboard_odometer_carry_undo")).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(VoltPalette.text)
                        .font(VoltType.button.font)
                        .padding(.top, 12)
                        .accessibilityIdentifier("odometer-carry-undo")
                    }
                    .padding(.horizontal, 24).padding(.top, 4).padding(.bottom, 16)
                }
            }
            .navigationTitle(TextCatalog.string("dashboard_odometer_carry_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(TextCatalog.string("common_close")) { dismiss() } }
            }
            .background(VoltPalette.background.ignoresSafeArea())
            #if DEBUG
            .renderAsk("home-odometer-carry-undo") { confirming = true }
            #endif
            .alert(TextCatalog.string("dashboard_odometer_carry_undo_title"), isPresented: $confirming) {
                Button(TextCatalog.string("common_cancel"), role: .cancel) {}
                Button(TextCatalog.string("dashboard_odometer_carry_undo_confirm"), role: .destructive) {
                    if model.undoOdometerCarry() { model.rides.notify(TextCatalog.string("dashboard_odometer_carry_removed")) }
                    dismiss()
                }
            } message: {
                Text(undoMessage(record))
            }
        }
        .presentationDetents([.medium, .large])
        // Opening it counts as seen: the number stops asking for attention.
        .onAppear { model.acknowledgeOdometerCarry() }
    }

    private func undoMessage(_ record: OdometerCarry?) -> String {
        guard let record, let last = record.last else { return "" }
        let after = record.copy()
        after.undo()
        let raw = record.hasBaseline ? record.lastRawKm : 0
        return TextCatalog.string("dashboard_odometer_carry_undo_message", text(after.displayKm(raw)), text(last.km), OdometerCarrySheet.date(last.wall))
    }

    /// An odometer reading as Home writes one, in the unit settings.
    private func text(_ km: Double) -> String {
        ReadingText.dashboard(key: "odometer_km", number: km, units: units, temperature: UnitPreferences.temperature()) ?? JavaFormat.fixed(km, 1)
    }

    /// DashboardScreen.carryDate: the day in the medium date style.
    static func date(_ wall: Int64) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        f.locale = AppSettingsState.displayLocale
        return f.string(from: Date(timeIntervalSince1970: Double(wall) / 1000))
    }

    /// DashboardScreen.carryRow: the name, then the amount at the line's end. Where the two don't fit one line (the
    /// largest sizes on a narrow phone) the amount goes under the name, so the name never breaks mid-word (G10).
    private func row(_ label: String, _ value: String) -> some View {
        let amount = Text(value).font(VoltType.rowValue.weight(.semibold).font).foregroundStyle(VoltPalette.text)
        return ViewThatFits(in: .horizontal) {
            HStack {
                Text(label).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted).lineLimit(1).fixedSize()
                Spacer(minLength: 12)
                amount.lineLimit(1).fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                WholeWordText(text: label).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted)
                WholeWordText(text: value).font(VoltType.rowValue.weight(.semibold).font).foregroundStyle(VoltPalette.text)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 40)
        .accessibilityElement(children: .combine)
    }
}
