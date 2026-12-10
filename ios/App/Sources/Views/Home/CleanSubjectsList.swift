// Clean Home's seven subjects (CleanSubjects.java), in Home's order (HubPages.SUBJECTS): each row has the subject's
// icon on a 33 pt raised tile, its name over a one-line summary, and the chevron; it opens the subject's page. While a
// maintenance check is due an orange dot leads Service's summary. A subject with no known state shows no line and keeps
// the row's height with its name centred. Each area registers its subject (AreaRegistry.subject); a subject the iPhone
// doesn't have yet is left out (home-STATE.md lists them).

import SwiftUI
import VoltKit

struct CleanSubjectsList: View {
    @EnvironmentObject private var model: AppModel
    /// Android's chevron (CleanSubjects: ui.icon("chevron", 15)).
    static let chevronPt: CGFloat = 15

    /// The SF Symbol standing in for each HubPages.icon key (Android's Ui glyphs).
    static func symbol(_ icon: String) -> String {
        switch icon {
        case "route": return "point.topleft.down.to.point.bottomright.curvepath"
        case "bolt": return "bolt.fill"
        case "bars": return "cellularbars"
        case "bulb": return "lightbulb"
        case "shield": return "shield"
        case "wrench": return "wrench.and.screwdriver"
        case "chart": return "chart.bar"
        default: return "circle"
        }
    }

    var body: some View {
        // The ride library publishes on its own (RideController), not through AppModel: the list watches it too, so Ride's
        // "Last ride 2.8 mi · today" comes as soon as the rides are read (CleanHomeScreen.lookForRide), not at the next
        // connection change.
        SubjectsRows(rides: model.rides)
    }
}

private struct SubjectsRows: View {
    @ObservedObject var rides: RideController
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let shown: [(String, AreaRegistry.Subject)] = HubPages.subjects.compactMap { id in AreaRegistry.shared.subjects[id].map { (id, $0) } }
        VoltCard(padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.0) { index, item in
                    if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
                    let summary: String? = item.1.summary(model)
                    SubjectRow(id: item.0, subject: item.1, summary: summary, dot: summary != nil && item.1.dot(model))
                }
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, VoltMetrics.groupCardPaddingVertical)
        }
        .accessibilityIdentifier("home-subjects")
    }
}

struct SubjectRow: View {
    let id: String
    let subject: AreaRegistry.Subject
    /// Its one-line summary and Service's due dot, worked out by the list (which watches the rides too).
    let summary: String?
    let dot: Bool
    @EnvironmentObject private var model: AppModel
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 33
    /// In Widgets Home's All sheet the row opens through the sheet, which closes first (WidgetsDockSheet).
    @Environment(\.sheetRowOpen) private var sheetRowOpen

    var body: some View {
        let title: String = HubPages.title(id) ?? id
        if let sheetRowOpen {
            Button { sheetRowOpen(subject.route) } label: { label(title) }.modifier(SubjectRowLook(id: id, title: title, summary: summary))
        } else {
            NavigationLink(value: subject.route) { label(title) }.modifier(SubjectRowLook(id: id, title: title, summary: summary))
        }
    }

    private func label(_ title: String) -> some View {
            HStack(spacing: 12) {
                // Android's line glyph (Ui.drawSymbol), 18 pt on the 33 pt raised tile, in the accent's text colour.
                VoltLineIcon(key: HubPages.icon(id), size: tile * 18 / 33, fallback: CleanSubjectsList.symbol(HubPages.icon(id)))
                    .foregroundStyle(VoltPalette.accentText)
                    .frame(width: tile, height: tile)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(VoltPalette.raised))
                    .accessibilityHidden(true)
                ZStack(alignment: .leading) {
                    // The row keeps the height it has with a summary while none is known, its name centred.
                    words(title: title, summary: summary ?? " ", dot: false).hidden()
                    words(title: title, summary: summary, dot: dot)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Android's 15 dp line chevron (ui.icon("chevron", 15, muted)), 8 dp after the words.
                VoltLineIcon(key: "chevron", size: CleanSubjectsList.chevronPt)
                    .foregroundStyle(VoltPalette.muted)
                    .padding(.leading, 8)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 5)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
    }

    static func spokenName(_ title: String, due: Bool) -> String {
        due ? TextCatalog.string("maintenance_tab_due", title) : title
    }

    private func words(title: String, summary: String?, dot: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(VoltTypeSpec(.medium, 15.5, .body).font)
                .foregroundStyle(VoltPalette.text)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let summary {
                HStack(spacing: 6) {
                    if dot { Circle().fill(ServicePalette.orange).frame(width: 8, height: 8) }
                    Text(summary)
                        .font(VoltTypeSpec(.regular, 13, .subheadline).font)
                        .foregroundStyle(VoltPalette.muted)
                        .lineLimit(1)
                }
            }
        }
    }
}

/// A subject row's button look and what VoiceOver reads, for its link and for the All sheet's button alike.
private struct SubjectRowLook: ViewModifier {
    let id: String, title: String, summary: String?
    @EnvironmentObject private var model: AppModel

    func body(content: Content) -> some View {
        content
            .buttonStyle(.voltRow)
            .accessibilityElement(children: .ignore)
            // While a check is due, the name says so, as the dot does (CleanSubjects.refresh: HubText.dueDescription).
            .accessibilityLabel(SubjectRow.spokenName(title, due: id == HubPages.service && model.serviceDue()))
            .accessibilityValue(summary ?? "")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("home-subject-" + id)
    }
}
