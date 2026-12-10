// A ride's route map (RidesScreen.phoneRide's mapPanel, PhoneOverview and expandMap): on a ride's details, the 300 pt
// map with its +, −, Expand and Fit buttons, then Route color, the legend and the inspected point's readings; full
// screen, the map filling the page under a "Route" heading, the same controls below it. The two share the route's
// view: Expand copies it in and closing copies it back. While the phone recording loads, a placeholder holds the map's
// place; one that can't be read shows "Route unavailable" with its files.
//
// The route draws on its own (RouteMapCanvas); Apple's map goes under it only while the rider's online map is on and
// agreed to (RouteMapStack, MapSettingsModel), with the Basemap and Dark map switches and the map's status line above
// Route color, as Android's mapPanel puts them.

import SwiftUI
import UIKit
import VoltKit

/// One map's view and what it shows: the model the canvas draws, the inspected point and the colouring.
final class RouteMapController: ObservableObject {
    let model: RouteMapModel
    @Published private(set) var selected: PhoneTrack.Point?
    @Published private(set) var metric = "power"
    /// Apple's map's status line: empty, or why it can't show (Android's mapStatus).
    @Published var mapStatus = ""
    /// Controls outside the map whose taps keep the inspected point (full screen's Close: its view goes back to the
    /// inline map with the point).
    var keepFrames: [CGRect] = []
    /// The canvas drawing it, told to draw again when the view changes.
    weak var canvas: RouteMapCanvas?
    /// Where the map is on screen, for a tap elsewhere on the page (RidesScreen.dismissOutsideMap).
    var frameOnScreen: CGRect = .zero

    init(points: [PhoneTrack.Point]) {
        model = RouteMapModel(points: points)
        model.selection = { [weak self] point in self?.selected = point }
        model.changed = { [weak self] in self?.canvas?.setNeedsDisplay() }
    }

    func choose(_ metric: String) {
        model.metric = metric
        self.metric = metric
    }

    /// Takes another map's view (Expand, and closing full screen): zoom, centre, colouring and inspected point.
    func copyView(from other: RouteMapController) {
        model.restore(other.model.viewState())
        metric = model.metric
    }

    /// A tap that completed outside the map clears its inspection.
    func tapped(at location: CGPoint) {
        if frameOnScreen.contains(location) || keepFrames.contains(where: { $0.contains(location) }) { return }
        model.clearSelection()
    }
}

/// The canvas (and Apple's map under it, when on) in SwiftUI.
struct RouteMapSurface: UIViewRepresentable {
    @ObservedObject var controller: RouteMapController
    let units: String
    /// Whether Apple's map shows under the route, and dark.
    var basemap = false
    var dark = false

    func makeUIView(context: Context) -> RouteMapStack {
        let stack = RouteMapStack(model: controller.model)
        stack.canvas.units = units
        controller.canvas = stack.canvas
        let controller = controller
        stack.status = { message in
            DispatchQueue.main.async { if controller.mapStatus != message { controller.mapStatus = message } }
        }
        stack.show(basemap: basemap, dark: dark)
        return stack
    }

    func updateUIView(_ stack: RouteMapStack, context: Context) {
        stack.canvas.units = units
        controller.canvas = stack.canvas
        stack.show(basemap: basemap, dark: dark)
        stack.canvas.setNeedsDisplay()
    }

    static func dismantleUIView(_ stack: RouteMapStack, coordinator: ()) {
        stack.canvas.model.cancel()
        stack.show(basemap: false, dark: false)
    }
}

// MARK: - The ride's details

/// RidesScreen.PhoneOverview's route block, right under the ride's heading.
struct RideRouteMap: View {
    let id: String
    /// The ride's phone recording once read; nil before (see `loaded`), or when there is none or it can't be read.
    let phone: PhoneTrack?
    let loaded: Bool
    let units: String
    @ObservedObject var rides: RideController
    /// Opens Export ride data (the notice's Phone data files).
    let files: () -> Void
    @StateObject private var holder = RouteMapHolder()

    var body: some View {
        let hasFiles = rides.hasPhoneFiles(id)
        if let phone, !phone.points.isEmpty {
            RouteMapInline(controller: holder.controller(for: phone), units: units, defaults: rides.settings)
        } else if !loaded && hasFiles {
            // A ride without phone files never reserves map space, so nothing flashes or jumps away.
            RouteMapPlaceholder()
        } else if loaded && phone == nil && rides.hasPhoneJournal(id) {
            RouteUnavailableNotice(files: files)
        }
    }
}

/// Keeps one controller per loaded track across the page's updates.
final class RouteMapHolder: ObservableObject {
    private var controller: RouteMapController?
    private var track: ObjectIdentifier?

    func controller(for phone: PhoneTrack) -> RouteMapController {
        if let controller, track == ObjectIdentifier(phone) { return controller }
        let made = RouteMapController(points: phone.points)
        controller = made
        track = ObjectIdentifier(phone)
        return made
    }
}

/// The inline map and its controls; Expand opens the full-screen copy.
struct RouteMapInline: View {
    @ObservedObject var controller: RouteMapController
    let units: String
    let defaults: UserDefaults
    @StateObject private var maps: MapSettingsModel
    @Environment(\.colorScheme) private var scheme
    @State private var full: RouteMapController?
    @State private var expanded = false

    init(controller: RouteMapController, units: String, defaults: UserDefaults) {
        self.controller = controller; self.units = units; self.defaults = defaults
        _maps = StateObject(wrappedValue: MapSettingsModel(defaults))
    }

    static let height: CGFloat = 300

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RouteMapSurface(controller: controller, units: units, basemap: maps.rideMapsOn, dark: maps.dark(scheme))
                .frame(height: RouteMapInline.height)
                .overlay(alignment: .bottomTrailing) {
                    VStack(spacing: 0) {
                        RouteMapButton(glyph: "plus", label: L.routeMapZoomIn, id: "route-map-zoom-in") { controller.model.zoomBy(1) }
                        RouteMapButton(glyph: "minus", label: L.routeMapZoomOut, id: "route-map-zoom-out") { controller.model.zoomBy(-1) }
                        RouteMapButton(glyph: "fit", label: L.routeMapExpand, id: "route-map-expand") { expand() }
                    }
                    .padding(.trailing, 6).padding(.bottom, 6)
                }
                .overlay(alignment: .topTrailing) {
                    RouteMapButton(glyph: "center", label: L.routeMapFit, id: "route-map-fit") { controller.model.fitRoute() }
                        .padding(.top, 6).padding(.trailing, 6)
                }
                .background(VoltPalette.surface)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { controller.frameOnScreen = $0 }
            RouteMapControls(controller: controller, maps: maps, units: units)
        }
        .fullScreenCover(isPresented: $expanded, onDismiss: closeExpanded) {
            if let full { RouteMapFullView(controller: full, maps: maps, units: units) }
        }
        .onAppear { RouteMapTaps.shared.add(controller) }
        .onDisappear { RouteMapTaps.shared.remove(controller) }
        .task { await renderSetup() }
    }

    /// Renders only (DEBUG): the scene's colouring, inspected point and full-screen map, once the map has its size.
    private func renderSetup() async {
        #if DEBUG
        guard RouteMapRender.metric != nil else { return }
        try? await Task.sleep(nanoseconds: 600_000_000)
        RouteMapRender.apply(controller) { expand() }
        #endif
    }

    private func expand() {
        guard !expanded else { return }
        let copy = RouteMapController(points: controller.model.points)
        copy.copyView(from: controller)
        full = copy
        expanded = true
    }

    /// Closing full screen keeps what was looked at there: its view comes back to the inline map.
    private func closeExpanded() {
        if let full { controller.copyView(from: full); full.model.close() }
        full = nil
    }
}

/// Route color, the legend and the inspected point's readings (mapPanel's controls, shared by both views).
struct RouteMapControls: View {
    @ObservedObject var controller: RouteMapController
    @ObservedObject var maps: MapSettingsModel
    let units: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RouteBasemapRow(maps: maps)
            RouteMapStatusLine(message: maps.rideMapsOn ? controller.mapStatus : "")
            RouteColorSelector(choice: RouteMapModel.metrics.firstIndex(of: controller.metric) ?? 0) { i in
                controller.choose(RouteMapModel.metrics[i])
            }
            .padding(.top, 6)
            RouteLegendView(legend: RouteMapText.legend(controller.model, units: units))
            if let point = controller.selected {
                RoutePointReadout(cells: RouteMapText.readout(point, units: units))
            }
        }
    }
}

// MARK: - Full screen (RidesScreen.expandMap)

struct RouteMapFullView: View {
    @ObservedObject var controller: RouteMapController
    @ObservedObject var maps: MapSettingsModel
    let units: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geometry in
            // The map keeps most of the display even with large text or a landscape window.
            let controlsHeight: CGFloat = min(180, max(64, geometry.size.height / 3))
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Text(L.routeMapTitle).font(VoltType.routeMapTitle.font).foregroundStyle(VoltPalette.text)
                        .accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    RouteMapButton(glyph: "close", label: L.routeMapCloseExpanded, id: "route-map-close") { close() }
                        // Close keeps the inspected point: its view goes back to the inline map (#793 review).
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { controller.keepFrames = [$0] }
                }
                .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 4)
                RouteMapSurface(controller: controller, units: units, basemap: maps.rideMapsOn, dark: maps.dark(scheme))
                    .overlay(alignment: .bottomTrailing) {
                        VStack(spacing: 0) {
                            RouteMapButton(glyph: "plus", label: L.routeMapZoomIn, id: "route-map-zoom-in") { controller.model.zoomBy(1) }
                            RouteMapButton(glyph: "minus", label: L.routeMapZoomOut, id: "route-map-zoom-out") { controller.model.zoomBy(-1) }
                            RouteMapButton(glyph: "center", label: L.routeMapFit, id: "route-map-fit") { controller.model.fitRoute() }
                        }
                        .padding(.trailing, 6).padding(.bottom, 6)
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { controller.frameOnScreen = $0 }
                ScrollView {
                    RouteMapControls(controller: controller, maps: maps, units: units)
                        .padding(.horizontal, 12).padding(.bottom, 8)
                }
                .frame(height: controlsHeight)
                .accessibilityLabel(L.routeMapControlsDescription)
            }
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .contentShape(Rectangle())
        .simultaneousGesture(SpatialTapGesture(coordinateSpace: .global).onEnded { controller.tapped(at: $0.location) })
    }

    private func close() { dismiss() }
}

// MARK: - Pieces

/// RidesScreen.mapButton: a 48 pt target, a 40 pt plate (the map plate at 235/255, an outline in dark) with 11 pt
/// corners, its 22 pt glyph in the plate's ink.
struct RouteMapButton: View {
    let glyph: String
    let label: String
    let id: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let plate = UIColor(hex: dark ? 0x111211 : 0x161716), ink = UIColor(hex: dark ? 0xF4F5F0 : 0xFFFFFF)
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        Button(action: action) {
            RideGlyph(key: glyph, size: 22)
                .foregroundStyle(Color(uiColor: ink))
                .frame(width: 40, height: 40)
                .background(shape.fill(Color(uiColor: plate).opacity(235.0 / 255)))
                .overlay(shape.strokeBorder(dark ? VoltPalette.outline : .clear, lineWidth: 1))
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

/// RidesScreen.mapSkeleton: the surface with a dashed road and a spinner, while the route loads.
struct RouteMapPlaceholder: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous).fill(VoltPalette.surface)
            .overlay {
                Canvas { context, size in
                    var road = Path()
                    let w = size.width, h = size.height
                    road.move(to: CGPoint(x: w * 0.12, y: h * 0.78))
                    road.addCurve(to: CGPoint(x: w * 0.60, y: h * 0.42), control1: CGPoint(x: w * 0.28, y: h * 0.30), control2: CGPoint(x: w * 0.46, y: h * 0.82))
                    road.addCurve(to: CGPoint(x: w * 0.88, y: h * 0.22), control1: CGPoint(x: w * 0.70, y: h * 0.16), control2: CGPoint(x: w * 0.82, y: h * 0.30))
                    context.stroke(road, with: .color(VoltPalette.outline), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                }
                .accessibilityHidden(true)
            }
            .overlay { ProgressView().tint(VoltPalette.accent).accessibilityHidden(true) }
            .frame(height: RouteMapInline.height)
            .accessibilityElement()
            .accessibilityLabel(L.routeMapLoading)
            .accessibilityIdentifier("route-map-loading")
    }
}

/// RidesScreen.routeNotice: "Route unavailable" in a card, with the ride's phone data files.
struct RouteUnavailableNotice: View {
    let files: () -> Void

    var body: some View {
        VoltCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(L.routeUnavailable).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                Button(action: files) {
                    Label { Text(L.routePhoneFiles) } icon: { Image(systemName: "arrow.down.to.line") }
                }
                .buttonStyle(VoltSecondaryButtonStyle())
                .accessibilityLabel(L.routePhoneFilesDescription)
                .accessibilityIdentifier("route-phone-files")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// RidesScreen.pointReadout: label-over-value cells (at least 96 pt), "—" muted where a reading was not measured.
struct RoutePointReadout: View {
    let cells: [RouteMapText.Cell]

    var body: some View {
        RideFlow(spacing: 6) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                VStack(alignment: .leading, spacing: 3) {
                    Text(cell.label).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).lineLimit(1)
                    Text(cell.value)
                        .font((cell.missing ? VoltType.routeReadoutValue.weight(.regular) : VoltType.routeReadoutValue).font)
                        .foregroundStyle(cell.missing ? VoltPalette.muted : VoltPalette.text)
                        .lineLimit(1)
                }
                .padding(.leading, 4).padding(.trailing, 8).padding(.vertical, 4)
                .frame(minWidth: 96, alignment: .leading)
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(cell.spoken)
            }
        }
        .padding(.top, 2).padding(.bottom, 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L.routeSelectionDescription)
        .accessibilityIdentifier("route-readout")
    }
}

// MARK: - Taps outside the map (RidesScreen.MapTouchScroll)

/// The ride maps on screen, so a completed tap anywhere else on the page clears their inspection.
final class RouteMapTaps {
    static let shared = RouteMapTaps()
    private var maps: [RouteMapController] = []

    func add(_ map: RouteMapController) { if !maps.contains(where: { $0 === map }) { maps.append(map) } }
    func remove(_ map: RouteMapController) { maps.removeAll { $0 === map } }
    func tapped(at location: CGPoint) { for map in maps { map.tapped(at: location) } }
}

extension View {
    /// On a page holding a ride map: a tap that completes anywhere outside the map clears what it inspects.
    func routeMapOutsideTaps() -> some View {
        simultaneousGesture(SpatialTapGesture(coordinateSpace: .global).onEnded { RouteMapTaps.shared.tapped(at: $0.location) })
    }
}

extension VoltType {
    /// The full-screen map's heading (20 sp bold) and a readout value (15 sp bold).
    static let routeMapTitle = VoltTypeSpec(.bold, 20, .title3)
    static let routeReadoutValue = VoltTypeSpec(.bold, 15, .body)
}
