// Battery & charging's invite to record charges and send them to Volt (ChargeInvite; MainActivity.chargeInviteBanner and
// ChargeInviteSheet.java): a card under the status banners, above CHARGING, on every model whenever a scooter is chosen.
// The card opens a sheet that explains it; its X hides it for good (charge_invite = dismissed, in Volt's settings, which
// travel with a backup). Closing the sheet any way keeps the card. Email to Volt's "sent" answer hides it too (it did its
// job); that row comes with Email to Volt.
//
// The card is a suggestion on the page's surface, not a tinted warning. Its chart tile gives way when a word of the
// title or its line wouldn't fit whole beside it (large text on a narrow phone): the words take its room, and no word is
// ever broken (#538 review, F03).

import SwiftUI
import VoltKit

/// What the invite's sheet asked for when it closed: Charge history & recordings, at its Record this charge row or not.
enum ChargeInviteOpen: Hashable {
    case history, record

    /// The page it opens, through the router as every page does (Route.batteryHistory, or the Record this charge one).
    var route: Route { self == .record ? .batteryHistoryRecord : .batteryHistory }
}

struct ChargeInviteBanner: View {
    @EnvironmentObject private var model: AppModel
    /// The sheet's choice once it has closed (the page pushes Charge history & recordings).
    let opens: (ChargeInviteOpen) -> Void
    @State private var answered = false
    @State private var sheet = false
    @State private var chosen: ChargeInviteOpen?
    @State private var width: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Android's card: 14/10/4/10 padding, the 36 pt tile with a 12 pt gap, and the X's 48 pt target.
    static let tile: CGFloat = 36, tileGap: CGFloat = 12, hide: CGFloat = 48

    var body: some View {
        Group {
            // ChargeInvite.shows: a scooter chosen, and no answer stored (read each time the page shows).
            if model.activeScooter != nil && !answered { card }
        }
        .onAppear {
            answered = ChargeInvite.answered(model.settings.object(forKey: ChargeInvite.KEY))
            #if DEBUG
            if BatteryRenders.opensInviteSheet { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { sheet = true } }
            #endif
        }
        .sheet(isPresented: $sheet, onDismiss: {
            if let chosen { self.chosen = nil; opens(chosen) }
        }) {
            ChargeInviteSheet(charges: model.charges) { chosen = $0; sheet = false }
        }
    }

    private var card: some View {
        HStack(spacing: 0) {
            Button { sheet = true } label: {
                HStack(spacing: Self.tileGap) {
                    if Self.tileFits(width: width, title: L.chargeInviteTitle, body: L.chargeInviteBody, typeSize: typeSize) {
                        Image(systemName: "chart.xyaxis.line")
                            .voltSymbol(17)
                            .foregroundStyle(VoltPalette.accentText)
                            .frame(width: Self.tile, height: Self.tile)
                            .background(RoundedRectangle(cornerRadius: VoltMetrics.rowIconRadius, style: .continuous).fill(VoltPalette.background))
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L.chargeInviteTitle).font(VoltType.inviteTitle.font).foregroundStyle(VoltPalette.text)
                        Text(L.chargeInviteBody).font(VoltType.inviteBody.font).foregroundStyle(VoltPalette.muted)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("battery-charge-invite")
            Button(action: hide) {
                Image(systemName: "xmark")
                    .voltSymbol(14, weight: .semibold)
                    .foregroundStyle(VoltPalette.muted)
                    .frame(width: Self.hide, height: Self.hide)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L.chargeInviteHide)
            .accessibilityIdentifier("battery-charge-invite-hide")
            .padding(.trailing, 4)
        }
        .frame(minHeight: 64)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(VoltPalette.surface))
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
        .transition(.opacity)
    }

    /// The X: stored at once, then the card leaves (a fade, none with Reduce Motion).
    private func hide() {
        model.settings.set(ChargeInvite.DISMISSED, forKey: ChargeInvite.KEY)
        if reduceMotion { answered = true } else { withAnimation(.easeInOut(duration: 0.22)) { answered = true } }
    }

    /// MainActivity's onMeasure: the tile shows when the widest word of the title and of its line each fit in the
    /// card's width less its padding, the tile's room and the X. Unmeasured (0) counts as fitting.
    static func tileFits(width: CGFloat, title: String, body: String, typeSize: DynamicTypeSize) -> Bool {
        guard width > 0 else { return true }
        let room = width - 14 - 4 - tile - tileGap - hide
        return widestWord(title, VoltType.inviteTitle.uiFont(typeSize)) <= room
            && widestWord(body, VoltType.inviteBody.uiFont(typeSize)) <= room
    }

    static func widestWord(_ text: String, _ font: UIFont) -> CGFloat {
        text.split(whereSeparator: { $0.isWhitespace }).reduce(0) { widest, word in
            max(widest, ceil((String(word) as NSString).size(withAttributes: [.font: font]).width))
        }
    }
}

/// ChargeInviteSheet: in plain words, record your charges, any charge helps, a charge to 100% helps most, keep the phone
/// near the scooter, then send them with Email to Volt; under the points, Record charges automatically (the same switch
/// as Charge history & recordings'), Record this charge, Charge history & recordings, and Not now.
struct ChargeInviteSheet: View {
    @ObservedObject var charges: ChargeRecordingController
    /// Closes the sheet; nil is Not now.
    let close: (ChargeInviteOpen?) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(L.chargeInviteTitle)
                    .font(VoltType.pageTitle.font)
                    .foregroundStyle(VoltPalette.text)
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L.chargeInviteIntro)
                    .font(VoltType.body.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                    .padding(.bottom, 6)
                ForEach(Array(L.chargeInviteSteps.enumerated()), id: \.offset) { _, step in ChargeInvitePoint(text: step) }
                AutoRecordRow(charges: charges, identifier: "charge-invite-auto")
                    .padding(.top, 14)
                Button(L.recordThisCharge) { close(.record) }
                    .buttonStyle(VoltPrimaryButtonStyle())
                    .accessibilityIdentifier("charge-invite-record")
                    .padding(.top, 4)
                Button(L.chargeHistoryPageTitle) { close(.history) }
                    .buttonStyle(VoltSecondaryButtonStyle())
                    .accessibilityIdentifier("charge-invite-open")
                    .padding(.top, 8)
                Button(L.notNow) { close(nil) }
                    .buttonStyle(VoltSecondaryButtonStyle())
                    .accessibilityIdentifier("charge-invite-not-now")
                    .padding(.top, 8)
            }
            .padding(22)
            .padding(.top, 8)
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .presentationDetents([.large])
        .accessibilityIdentifier("charge-invite-sheet")
    }
}

/// One point of the sheet's list: a small accent dot beside its sentence, which wraps under itself.
struct ChargeInvitePoint: View {
    let text: String
    @ScaledMetric(relativeTo: .subheadline) private var dotTop: CGFloat = 7

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(VoltPalette.accent).frame(width: 6, height: 6).padding(.top, dotTop).accessibilityHidden(true)
            Text(text)
                .font(VoltType.rowValue.font)
                .foregroundStyle(VoltPalette.text)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 6)
        .padding(.bottom, 2)
    }
}
