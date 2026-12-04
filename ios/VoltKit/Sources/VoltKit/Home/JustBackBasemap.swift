// JustBackBasemap.java, line for line, for the Just back card's map (owner, Nov 19 2026): the route's Web Mercator box,
// the scale its outline gives the map, the zoom (no map for a route only a few metres across), and whether the route
// reaches under the card's basemap switch. Android's summary is AppleMaps.summary. Android's darkTiles colour matrix
// has no iPhone counterpart: Apple's own dark map is used (IOS-ANDROID-DIFFERENCES.md, Maps). On the iPhone the card's
// switch is its own key (AppleMaps.cardKey), never Android's just_back_basemap.

import Foundation

public enum JustBackBasemap {
    /// Android's key for the card's switch, which the iPhone never writes (carried through backups as it came).
    public static let ANDROID_KEY = "just_back_basemap"
    /// The size a tile is drawn at its own zoom on the card (JustBackView.TILE_DP): one zoom finer than the ride maps.
    public static let TILE_DP = 128.0
    /// The deepest zoom the card shows a map at (MapSource.maximumTileZoom for OpenStreetMap, Volt's default).
    public static let MAX_ZOOM = 19

    static let maxLatitude = 85.05112878

    /// Web Mercator x of a longitude, 0 to 1 across the world (as RouteMapView).
    public static func x(_ longitude: Double) -> Double { (longitude + 180) / 360 }

    /// Web Mercator y of a latitude, 0 at the top of the world, 1 at the bottom (as RouteMapView).
    public static func y(_ latitude: Double) -> Double {
        let lat = Swift.max(-maxLatitude, Swift.min(maxLatitude, latitude)) * Double.pi / 180
        return (1 - log(tan(lat) + 1 / cos(lat)) / Double.pi) / 2
    }

    /// The fixes' box in Web Mercator world units, [west, north, east, south], east possibly above 1 for a ride across
    /// the 180th meridian (longitudes taken on the first fix's side, as RouteMapView.fit does); nil for no fixes.
    public static func box(_ latitudes: [Double], _ longitudes: [Double]) -> [Double]? {
        let count = Swift.min(latitudes.count, longitudes.count)
        if count == 0 { return nil }
        let anchor = x(longitudes[0])
        var west = anchor, east = anchor, north = y(latitudes[0]), south = north
        for i in 0..<count {
            var px = x(longitudes[i])
            if px - anchor > 0.5 { px -= 1 }
            if px - anchor < -0.5 { px += 1 }
            west = Swift.min(west, px); east = Swift.max(east, px)
            let py = y(latitudes[i])
            north = Swift.min(north, py); south = Swift.max(south, py)
        }
        return [west, north, east, south]
    }

    /// The world size for a ride without extent (a single place): zoom 16 at tilePx tiles.
    public static func singlePlaceWorld(_ tilePx: Double) -> Double { tilePx * 65536 }

    /// Points per world unit for the card's outline (RouteThumb: [width, height, points…], the longer side 1) drawn
    /// `scale` points per outline unit over the box: the mean of the two sides' ratios; singlePlaceWorld without extent.
    public static func world(_ outline: [Float]?, _ box: [Double]?, _ scale: Float, _ tilePx: Double) -> Double {
        var sum = 0.0, sides = 0
        if let outline, let box, outline.count >= 2, box.count >= 4, scale > 0 {
            let across = box[2] - box[0], down = box[3] - box[1]
            if outline[0] > 1e-4 && across > 1e-12 { sum += Double(outline[0] * scale) / across; sides += 1 }
            if outline[1] > 1e-4 && down > 1e-12 { sum += Double(outline[1] * scale) / down; sides += 1 }
        }
        return sides == 0 ? singlePlaceWorld(tilePx) : sum / Double(sides)
    }

    /// The zoom whose tiles are drawn at least tilePx, at most maxZoom; -1 when even maxZoom's would be drawn more than 8
    /// times their size (a route only a few metres across), where a map would show nothing readable.
    public static func tileZoom(_ world: Double, _ tilePx: Double, _ maxZoom: Int) -> Int {
        if !(world > 0) || !(tilePx > 0) { return -1 }
        let exact = log(world / tilePx) / log(2.0)
        let zoom = Int(Swift.max(0, Swift.min(Double(maxZoom), (exact + 1e-9).rounded(.down))))
        return exact - Double(zoom) > 3 + 1e-9 ? -1 : zoom
    }

    /// Whether the route drawn from (ox, oy) at `scale` points per outline unit touches the rectangle [left, top, right,
    /// bottom] grown by pad: a fix inside it, or a stretch between two fixes crossing it.
    public static func touches(_ outline: [Float]?, _ ox: Float, _ oy: Float, _ scale: Float, _ rect: [Float], _ pad: Float) -> Bool {
        guard let outline, outline.count >= 4, rect.count >= 4 else { return false }
        let left = rect[0] - pad, top = rect[1] - pad, right = rect[2] + pad, bottom = rect[3] + pad
        var px = ox + outline[2] * scale, py = oy + outline[3] * scale
        if px >= left && px <= right && py >= top && py <= bottom { return true }
        var i = 4
        while i + 1 < outline.count {
            let qx = ox + outline[i] * scale, qy = oy + outline[i + 1] * scale
            if crosses(px, py, qx, qy, left, top, right, bottom) { return true }
            px = qx; py = qy
            i += 2
        }
        return false
    }

    /// Whether the segment from (ax, ay) to (bx, by) meets the box (Liang-Barsky clipping).
    static func crosses(_ ax: Float, _ ay: Float, _ bx: Float, _ by: Float, _ left: Float, _ top: Float, _ right: Float, _ bottom: Float) -> Bool {
        var t0 = 0.0, t1 = 1.0
        let dx = Double(bx - ax), dy = Double(by - ay)
        let p = [-dx, dx, -dy, dy]
        let q = [Double(ax - left), Double(right - ax), Double(ay - top), Double(bottom - ay)]
        for i in 0..<4 {
            if p[i] == 0 { if q[i] < 0 { return false }; continue }
            let t = q[i] / p[i]
            if p[i] < 0 { if t > t1 { return false }; if t > t0 { t0 = t } } else { if t < t0 { return false }; if t < t1 { t1 = t } }
        }
        return true
    }

    /// The area the card's map shows, as fractions of the world (Web Mercator, as RouteMapModel.visibleWorld), for a
    /// panel `width` × `height` with the outline drawn from (ox, oy) at `scale`: the box's centre on the outline's
    /// centre, at the world size the outline gives (JustBackView.drawTiles). Nil when no map is shown (tileZoom -1).
    public static func visible(outline: [Float], box: [Double], ox: Float, oy: Float, scale: Float, width: Double, height: Double)
        -> (x: Double, y: Double, width: Double, height: Double)? {
        guard outline.count >= 2, box.count >= 4 else { return nil }
        let w = world(outline, box, scale, TILE_DP)
        guard tileZoom(w, TILE_DP, MAX_ZOOM) >= 0 else { return nil }
        let centreX = Double(ox) + Double(outline[0] * scale) / 2, centreY = Double(oy) + Double(outline[1] * scale) / 2
        let left = (box[0] + box[2]) / 2 - centreX / w, top = (box[1] + box[3]) / 2 - centreY / w
        return (left, top, width / w, height / w)
    }
}
