// Clean Home's Just back moment (JustBackFit.java, line for line): the Battery tile's signed change, the distance's
// size, how the room between the ended line and the tiles is shared, and the tiles' name and value sizes; and the route
// outline the card draws (RidesScreen.readThumb), from the phone journal's GPS fixes.

import Foundation

public enum JustBackFit {
    /// The distance's size at 1x (about 60, as the mock-up renders "6.2 mi"); its unit is DISTANCE_UNIT_RATIO of it.
    public static let DISTANCE_SP: Float = 60, DISTANCE_UNIT_RATIO: Float = 0.4
    /// How much large text may grow the distance.
    public static let DISTANCE_MAX_GROWTH: Float = 1.15
    /// The least height the route panel shows at.
    public static let MIN_ROUTE_DP = 56
    /// A tile value's size at 1x (21) and its unit's share of it.
    public static let VALUE_SP: Float = 21, VALUE_UNIT_RATIO: Float = 0.62
    /// A tile name's size at 1x.
    public static let NAME_SP: Float = 12.5
    /// The least share of its size a tile name takes to stay on one line (ChargingFit.TILE_LABEL_MIN_SCALE).
    public static let NAME_MIN_SCALE: Float = ChargingFit.TILE_LABEL_MIN_SCALE
    /// JustBackView's gaps above the route panel and above the tiles, the distance's line box share, its floor.
    public static let ROUTE_GAP_DP = 6, TILES_GAP_DP = 8, CLOSE_DISC_DP = 30
    public static let DISTANCE_LINE: Float = 1.16, DISTANCE_FLOOR_SP: Float = 28

    /// JustBackFit.signedChange: "−18" for a ride that used 18% (a true minus), "+2" for a gain, "0"; nil when unknown.
    public static func signedChange(_ dropPercent: Double?) -> String? {
        guard let drop = dropPercent, drop.isFinite else { return nil }
        let size = Int64((abs(drop) + 0.5).rounded(.down))
        if size == 0 { return "0" }
        return (drop > 0 ? "\u{2212}" : "+") + String(size)
    }

    /// JustBackFit.distanceSp: the distance's size in sp at the text scale (the caller multiplies by the scale).
    public static func distanceSp(_ textScale: Float) -> Float {
        let scale: Float = textScale.isNaN || textScale <= 0 ? 1 : textScale
        return DISTANCE_SP * min(scale, DISTANCE_MAX_GROWTH) / scale
    }

    /// JustBackFit.split: [distance box, route panel, route gap] for the room between the ended line and the tiles.
    public static func split(_ room: Int, distanceFull: Int, distanceFloor: Int, minRoute: Int, routeGap: Int) -> [Int] {
        let left = max(0, room)
        if left - distanceFull - routeGap >= minRoute { return [distanceFull, left - distanceFull - routeGap, routeGap] }
        if left - distanceFloor - routeGap >= minRoute { return [left - routeGap - minRoute, minRoute, routeGap] }
        return [max(min(distanceFull, distanceFloor), left), 0, 0]
    }

    /// JustBackFit.nameScale: the share of their size the tile names take so each stays on one line.
    public static func nameScale(_ widths: [Float], room: Float, fullSp: Float, floorSp: Float) -> Float {
        let widest = widths.max() ?? 0
        if widest <= room { return 1 }
        if room <= 0 || fullSp <= 0 { return 1 }
        let least = max(NAME_MIN_SCALE, min(1, floorSp / fullSp))
        let scale: Float = (room / widest * 100).rounded(.down) / 100
        return scale >= least ? scale : 1
    }

    /// JustBackFit.valueSize: `top` where the value fits, else the size it shrinks to, not under `floor`; -1 below that.
    public static func valueSize(_ top: Float, floor: Float, widthAtTop: Float, room: Float) -> Float {
        if widthAtTop <= room { return top }
        if widthAtTop <= 0 || room <= 0 { return -1 }
        let size: Float = (top * room / widthAtTop * 100).rounded(.down) / 100
        return size >= floor ? size : -1
    }

    /// JustBackFit.rowValueSize: the one size every tile value takes, the smallest fit.
    public static func rowValueSize(_ top: Float, _ fits: [Float]) -> Float {
        var size = top
        for fit in fits where fit > 0 { size = min(size, fit) }
        return size
    }
}

/// RidesScreen.readThumb: a ride's route outline from its phone journal's GPS rows (accuracy 35 m or better), up to 64
/// fixes spread over the ride (longitudes on the first fix's side of the 180th meridian), normalised so the longer side
/// is 1: [width, height, x0, y0, x1, y1, ...]. Empty when the
/// ride has no usable fix (or the file is missing or over 16 MB). With `area`, also the outline's fixes' Web Mercator box
/// (JustBackBasemap.box, for the card's map), left nil without a route.
public enum RouteThumb {
    public static func read(_ url: URL) -> [Float] {
        var area: [Double]?
        return read(url, area: &area)
    }

    public static func read(_ url: URL, area: inout [Double]?) -> [Float] {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber,
              size.int64Value <= 16 * 1024 * 1024, let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return outline(text, area: &area)
    }

    public static func outline(_ csv: String) -> [Float] {
        var area: [Double]?
        return outline(csv, area: &area)
    }

    public static func outline(_ csv: String, area: inout [Double]?) -> [Float] {
        var fixes: [(Double, Double)] = []
        for line in csv.split(separator: "\n", omittingEmptySubsequences: true) where line.hasPrefix("GPS,") {
            let v = line.split(separator: ",", omittingEmptySubsequences: false)
            guard v.count >= 6, let lat = Double(v[3]), let lon = Double(v[4]), let accuracy = Double(v[5]) else { continue }
            if lat.isNaN || lon.isNaN || abs(lat) > 90 || abs(lon) > 180 || !(accuracy >= 0 && accuracy <= 35) { continue }
            fixes.append((lat, lon))
        }
        if fixes.isEmpty { return [] }
        let count = min(64, fixes.count)
        let latitude = fixes.reduce(0.0) { $0 + $1.0 } / Double(fixes.count)
        let cosine = max(0.05, cos(latitude * .pi / 180))
        var xs = [Double](), ys = [Double](), latitudes = [Double](), longitudes = [Double]()
        // Longitudes on the first fix's side of the 180th meridian, as JustBackBasemap.box takes them, so a ride across it
        // keeps its shape and lies over its map (Android's readThumb takes them raw: IOS-ANDROID-DIFFERENCES.md).
        let anchor = fixes[0].1
        for i in 0..<count {
            let index = count <= 1 ? 0 : Int(Int64(i) * Int64(fixes.count - 1) / Int64(count - 1))
            var longitude = fixes[index].1
            if longitude - anchor > 180 { longitude -= 360 } else if longitude - anchor < -180 { longitude += 360 }
            xs.append(longitude * cosine)
            ys.append(-fixes[index].0)
            latitudes.append(fixes[index].0); longitudes.append(fixes[index].1)
        }
        area = JustBackBasemap.box(latitudes, longitudes)
        let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
        let span = max(maxX - minX, maxY - minY)
        if span < 1e-7 { return [Float](repeating: 0, count: 2 + 2 * count) }
        var out: [Float] = [Float((maxX - minX) / span), Float((maxY - minY) / span)]
        for i in 0..<count { out.append(Float((xs[i] - minX) / span)); out.append(Float((ys[i] - minY) / span)) }
        return out
    }
}

/// TileFit.java: how Just back's three small tiles fit their names whole: three in a row while every name fits a third
/// (at most nameLines lines, no word broken inside), else two in a row with the last spanning the second row, then the
/// same with the tight padding, else three with a too-wide name on one line ending in an ellipsis.
public enum TileFit {
    public enum Layout: Equatable, Sendable { case three, two, twoTight, threeCut }

    public static func columns(_ names: [String], width: (String) -> Double, thirdRoom: Double, nameLines: Int) -> Int {
        for name in names where !fits(name, width: width, room: thirdRoom, maxLines: nameLines) { return 2 }
        return 3
    }

    public static func layout(_ names: [String], width: (String) -> Double, thirdRoom: Double, nameLines: Int, twoRowHeight: Double,
                              tightHeight: Double, room: Double) -> Layout {
        if columns(names, width: width, thirdRoom: thirdRoom, nameLines: nameLines) == 3 { return .three }
        if twoRowHeight <= room { return .two }
        if tightHeight <= room { return .twoTight }
        return .threeCut
    }

    /// nameLines while every word fits the room on its own, else 1 (a word too wide ends in an ellipsis, never broken).
    public static func nameLines(_ name: String?, width: (String) -> Double, room: Double, nameLines: Int) -> Int {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return nameLines }
        for word in trimmed.split(whereSeparator: { $0.isWhitespace }) where width(String(word)) > room { return 1 }
        return nameLines
    }

    /// Whether text fits room in at most maxLines lines, wrapped greedily at spaces, no word broken inside.
    public static func fits(_ text: String?, width: (String) -> Double, room: Double, maxLines: Int) -> Bool {
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return true }
        if maxLines < 1 || room <= 0 { return false }
        var lines = 1
        var line = ""
        for part in trimmed.split(whereSeparator: { $0.isWhitespace }) {
            let word = String(part)
            if width(word) > room { return false }
            let joined = line.isEmpty ? word : line + " " + word
            if width(joined) <= room { line = joined; continue }
            lines += 1
            if lines > maxLines { return false }
            line = word
        }
        return true
    }
}
