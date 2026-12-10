// Clean Home's header (CleanHomeScreen with CleanHeaderFit): the status line on its own band, its text TOP_DP under the
// header's top (right under the status bar), then the scooter's name in a 48 pt row with the header buttons beside it,
// BOTTOM_DP under it, and the top area right below: about 80 pt at the default size, as Android's ~80 dp.
//
// The name takes the first that fits beside the buttons: one line at full size, one line smaller (down to 16 of 23),
// two lines of whole words at full size, two lines smaller; only then is its second line cut (CleanHeaderFit.name). Its
// lines are HomeNameText's: broken where the system's line breaking allows, a word too long for its line cut with "…", never broken.
// Each button is a 40 pt disc (raised on light, the surface on dark) with an 18 pt line icon in a 48 pt target.
//
// Search: Android's phone header has Search before Settings, the name's room less two buttons
// (CleanHeaderFit.nameRoomDp(row, 2)); without a Search action it is Android's one-button header (Settings alone).


import SwiftUI
import VoltKit

struct CleanHomeHeader: View {
    let state: DashboardState
    /// The connection the status line's details describe (MainActivity.showConnectionDetails), and its actions.
    var connection: ScooterConnection?
    var connect: () -> Void
    var allowBluetooth: () -> Void
    var openScooters: (() -> Void)?
    var openSettings: (() -> Void)?
    /// Hub search (HubSearchScreen), from its button before Settings.
    var openSearch: (() -> Void)? = nil
    @State private var showingDetails = false
    @State private var rowWidth: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Buttons beside the name: Search and Settings, as Android's phone header.
    static let buttons = 2
    private var buttonCount: Int { (openSearch == nil ? 0 : 1) + (openSettings == nil ? 0 : 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The status line's band: its text and the room above it, all one target (CleanHeaderFit.statusTargetDp).
            // Its tooltip, as Widgets Home's: "Connection details" (Clean Home reuses DashboardScreen.statusLine).
            TooltipButton(tooltip: TextCatalog.string("dashboard_connection_details"), action: { showingDetails = connection != nil }) {
                HomeStatusText(state: state)
                    .padding(.top, CGFloat(CleanHeaderFit.topDp))
                    .frame(maxWidth: .infinity, alignment: .bottomLeading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.voltRow)
            .sheet(isPresented: $showingDetails) {
                if let connection { ConnectionDetailsSheet(connection: connection, connect: connect, allowBluetooth: allowBluetooth) }
            }
            HStack(alignment: .bottom, spacing: 0) {
                nameView
                if let openSearch {
                    CleanHeaderButton(icon: "search", spoken: HubSearch.fieldDescription, action: openSearch)
                        .accessibilityIdentifier("home-search")
                        .padding(.leading, CGFloat(CleanHeaderFit.buttonGapDp))
                }
                if let openSettings {
                    // The gap stands between the name and the first button only (CleanHeaderFit.buttonsDp).
                    CleanHeaderButton(icon: "gear", spoken: L.settings, action: openSettings)
                        .padding(.leading, openSearch == nil ? CGFloat(CleanHeaderFit.buttonGapDp) : 0)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
        }
        .padding(.bottom, CGFloat(CleanHeaderFit.bottomDp))
        #if DEBUG
        .onAppear {
            // The connection details over Home (renders).
            // home-connection and P8's home-connection-offline / -refused (ScooterCardsRenders).
            if RenderSetup.current?.screen.hasPrefix("home-connection") == true {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { showingDetails = true }
            }
        }
        #endif
    }

    /// The name's fit for the row's room (CleanHeaderFit.name), widths at its full size.
    static func fit(_ name: String, rowWidth: CGFloat, font: UIFont, buttons: Int = CleanHomeHeader.buttons) -> CleanHeaderFit.Name {
        let room: Float = CleanHeaderFit.nameRoomDp(Float(rowWidth), buttons: buttons)
        // HomeNameLines.shown: a very long saved name is measured only as far as two lines could show.
        return CleanHeaderFit.name(HomeNameLines.shown(name), room) { text in
            Float(ceil((text as NSString).size(withAttributes: [.font: font]).width))
        }
    }

    private var nameView: some View {
        let full = VoltType.homeName
        let fit: CleanHeaderFit.Name = rowWidth > 0 ? CleanHomeHeader.fit(state.title, rowWidth: rowWidth, font: full.uiFont(typeSize), buttons: buttonCount)
            : CleanHeaderFit.name(nil, 0) { _ in 0 }   // unmeasured: one line at full size
        // Its lines break where the system allows (never inside a word), and a word too long even at the smallest size ends in "…" (HomeNameLines).
        let room = CGFloat(CleanHeaderFit.nameRoomDp(Float(rowWidth), buttons: buttonCount))
        let text = HomeNameText(title: state.title, room: rowWidth > 0 ? room : 0, maxLines: fit.lines, scale: fit.scale)
        return Group {
            if let openScooters {
                Button(action: openScooters) {
                    text.frame(maxWidth: .infinity, minHeight: CGFloat(CleanHeaderFit.targetDp), alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.voltRow)
                .accessibilityLabel(L.switchScooterDescription(state.title))
            } else {
                text.frame(maxWidth: .infinity, minHeight: CGFloat(CleanHeaderFit.targetDp), alignment: .leading)
            }
        }
    }
}

/// A round header button (CleanHomeScreen.round): a 40 pt disc inside a 48 pt target with an 18 pt line icon, raised on
/// light and the surface on dark. Fixed: header buttons don't grow with the text size.
struct CleanHeaderButton: View {
    let icon: String
    let spoken: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    static let iconPt: CGFloat = 18

    var body: some View {
        // Its name on a long press, as Android's setTooltipText (parity A19).
        TooltipButton(tooltip: spoken, name: spoken, action: action) {
            VoltLineIcon(key: icon, size: CleanHeaderButton.iconPt)
                .foregroundStyle(VoltPalette.text)
                .frame(width: CGFloat(CleanHeaderFit.discDp), height: CGFloat(CleanHeaderFit.discDp))
                .background(Circle().fill(scheme == .dark ? VoltPalette.surface : VoltPalette.raised))
                .frame(width: CGFloat(CleanHeaderFit.targetDp), height: CGFloat(CleanHeaderFit.targetDp))
                .contentShape(Circle())
        }
        .buttonStyle(.voltDisc)
    }
}
