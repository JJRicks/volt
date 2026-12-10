// Clean Home's four quick actions (QuickAccessGrid's round buttons, QuickActionLayout): a 54 pt circle with the icon,
// one short name on one line under it, four equal columns while each column holds them, else two rows of two. The row
// picks one size for every name (QuickActionLayout.names: a shorter name before smaller text, never under 75%, else the
// icon alone with its spoken name). A circle is filled red only from the scooter's readback (a control switched on, a
// ride recording, the lock locked), never from the tap; the lock with no known state has a dashed ring.

import SwiftUI
import UIKit
import VoltKit

/// One round action as Home shows it.
struct CleanQuickItem: Identifiable {
    let id: String
    let entry: QuickAccessActions.Entry
    let state: QuickActionLayout.State?
    /// A change is in flight (its spinner).
    let pending: Bool
    /// What VoiceOver says after the name ("On", "Locked"), if anything.
    let spokenState: String?
    /// Drawn at 65% though it has no state look of its own (a charge action that can't act now: QuickAccessGrid's alpha).
    var dimmed = false
    /// A control with no live value: its name ends ", last seen" for VoiceOver (QuickAccessGrid's
    /// dashboard_model_tile_desc_last_seen, as Search's saved rows say it).
    var lastSeen = false
    /// Its readback has no words (CleanHomeQuickLogic.unreadable): its name ends ", unreadable value" for VoiceOver
    /// (QuickAccessGrid's dashboard_model_tile_desc_unreadable).
    var unreadable = false

    /// What VoiceOver says as its name: the entry's, with why it shows no live value.
    var spokenName: String {
        entry.label + (unreadable ? TextCatalog.string("dashboard_model_tile_desc_unreadable")
            : lastSeen ? TextCatalog.string("dashboard_model_tile_desc_last_seen") : "")
    }
}

struct CleanQuickActions: View {
    let items: [CleanQuickItem]
    let tap: (String) -> Void
    /// Touch and hold (VoiceOver: the "Edit Home" action): Edit Home; nil where it isn't offered.
    var edit: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    private var nameSize: CGFloat {
        let style = Font.TextStyle.subheadline
        let metrics = UIFontMetrics(forTextStyle: .subheadline)
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        return metrics.scaledValue(for: CGFloat(QuickActionLayout.nameSp) * VoltTextScale.factor(for: style), compatibleWith: traits)
    }

    var body: some View {
        let columns: Int = QuickActionLayout.columns(Float(width), items.count)
        let column: Float = QuickActionLayout.column(Float(width), columns)
        let size: CGFloat = nameSize
        let font = UIFont(name: Saira.Weight.regular.rawValue, size: size) ?? .systemFont(ofSize: size)
        let measure: (String, Float) -> Float = { text, scale in
            let scaled = font.withSize(size * CGFloat(scale))
            return Float(ceil((text as NSString).size(withAttributes: [.font: scaled]).width))
        }
        let names: [QuickActionLayout.Name] = width > 0
            ? QuickActionLayout.names(QuickActionLayout.room(column), measure, items.map { HomeRoundNames.ladder($0.entry) })
            : items.map { _ in QuickActionLayout.Name(text: nil, scale: 1) }
        let circle = CGFloat(QuickActionLayout.circle(column))
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: CGFloat(QuickActionLayout.gapDp), alignment: .top), count: max(1, columns)),
                  spacing: CGFloat(QuickActionLayout.gapDp)) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                RoundAction(item: item, name: names[index], circle: circle, nameSize: size, tap: { tap(item.id) }, edit: edit)
            }
        }
        // minWidth 0: the row takes the width it's offered, never its names' (sized from `width`), so it narrows when the
        // window does while Volt runs (the iPhone Duo turned upright when open; ChargingHero has the same note).
        .frame(minWidth: 0, maxWidth: .infinity)
        .background(GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in width = w } })
        .accessibilityIdentifier("home-quick-actions")
    }
}

private struct RoundAction: View {
    let item: CleanQuickItem
    let name: QuickActionLayout.Name
    let circle: CGFloat
    let nameSize: CGFloat
    let tap: () -> Void
    let edit: (() -> Void)?
    /// The finger is down on it: Android's ripple (QuickAccessGrid.updateBackground: the accent at 40/255 over the whole
    /// item, 12 pt corners) shows while it is.
    @State private var pressed = false

    var body: some View {
        let look = item.state?.look ?? .off
        let on = look == .on
        let unknown = look == .unknown
        let dimmed = item.state?.dimmed == true || item.dimmed
        VStack(spacing: CGFloat(QuickActionLayout.nameGapDp)) {
            ZStack {
                if unknown {
                    Circle().strokeBorder(VoltPalette.muted, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                } else {
                    Circle().fill(on ? VoltPalette.accent : VoltPalette.raised)
                }
                // Android's line glyph, 22 pt in the circle; a speedometer that isn't Ride has the max marker (roundGlyph).
                VoltLineIcon(key: CleanQuickActions.glyph(item), size: 22,
                             fallback: CleanQuickActions.symbol(item.entry.icon, open: item.state?.open == true))
                    .foregroundStyle(on ? Color.white : unknown ? VoltPalette.muted : VoltPalette.text)
                if item.pending { ProgressView().scaleEffect(1.4).tint(CleanQuickActions.spinnerTint(on: on)) }
            }
            .frame(width: circle, height: circle)
            if let text = name.text {
                Text(text)
                    // Sized here already (Dynamic Type, Volt's text size, the row's one scale): no second scaling.
                    .font(.custom(Saira.Weight.regular.rawValue, fixedSize: nameSize * CGFloat(name.scale)))
                    .foregroundStyle(VoltPalette.muted)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        // QuickAccessGrid: a last-known or blocked action (its circle and its name) at 65%.
        .opacity(dimmed ? 0.65 : 1)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .top)
        .voltPress(pressed, tint: CleanQuickActions.pressTint, shape: CleanQuickActions.pressShape, scales: false)
        .contentShape(Rectangle())
        .onTapGesture(perform: tap)
        .onLongPressGesture(minimumDuration: 0.5, perform: { edit?() }, onPressingChanged: { pressed = $0 })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.spokenName)
        .accessibilityValue(item.spokenState ?? "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { tap() }
        .accessibilityActions {
            if let edit { Button(TextCatalog.string("home_edit_title"), action: edit) }
        }
        .accessibilityIdentifier("quick-action:" + item.id)
    }
}

extension CleanQuickActions {
    /// A round action's press (QuickAccessGrid.updateBackground, Clean): the accent at 40/255 over the whole item in
    /// 12 pt corners, no shrink (parity A16).
    static var pressTint: Color { VoltPress.discTint }
    static let pressShape = VoltPressShape.rounded(12)

    /// A pending action's spinner: white on an on-state circle (the accent fill, which the accent text colour matches in
    /// the light theme, so it vanished there: #1066 F03), as the glyph is; the accent text colour on every other circle.
    static func spinnerTint(on: Bool) -> Color { on ? .white : VoltPalette.accentText }

    /// The line glyph a round action draws: the lock open while unlocked, Cruise's speedometer with the max marker.
    static func glyph(_ item: CleanQuickItem) -> String {
        let icon = item.entry.icon == "lock" && item.state?.open == true ? "unlock" : item.entry.icon
        return HomeQuickActions.roundGlyph(item.id, icon)
    }

    /// The SF Symbol for an entry's icon key (Android's Ui glyphs, as QuickAccessGrid draws them).
    static func symbol(_ icon: String, open: Bool) -> String {
        switch icon {
        case "speed": return "speedometer"
        case "record": return "record.circle"
        case "bolt": return "bolt.fill"
        case "clock": return "clock"
        case "battery": return "battery.75percent"
        case "recovery": return "arrow.triangle.2.circlepath"
        case "lights": return "lightbulb"
        case "star": return "sparkles"
        case "lock": return open ? "lock.open" : "lock"
        case "sound": return "speaker.wave.2"
        case "shield": return "shield"
        case "hill": return "mountain.2"
        case "walk": return "figure.walk"
        case "ruler": return "ruler"
        case "route": return "point.topleft.down.to.point.bottomright.curvepath"
        case "search": return "magnifyingglass"
        case "stats": return "chart.bar"
        case "rides": return "list.bullet"
        case "scooter": return "scooter"
        case "pencil": return "pencil"
        case "settings": return "gearshape"
        case "lab": return "flask"
        case "history": return "clock.arrow.circlepath"
        case "info": return "info.circle"
        default: return "slider.horizontal.3"
        }
    }
}
