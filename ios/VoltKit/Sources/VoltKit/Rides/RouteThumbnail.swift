// All rides' route thumbnails (RidesScreen.readThumb and RouteThumb) and the saved rides' size (measureStorage).
//
// readThumb reads only the accepted GPS fixes from a ride's phone journal (<id>-phone.csv: accuracy 0 to 35 m, never a
// file over 16 MB) and keeps a 64-point outline: x is the longitude scaled by the cosine of the fixes' mean latitude,
// y the latitude flipped, both normalised by the larger of the two spans. The result is Android's float array:
// [width, height, x0, y0, x1, y1, ...] in 0...1; one point (or a route that never moved) is [0, 0, x, y...] at 0; no
// route is empty. RouteThumb draws it in a 52 x 40 square.

import Foundation

public enum RouteThumbnail {
    /// The journal's size limit (16 MB).
    public static let maxBytes: Int64 = 16 * 1024 * 1024
    /// The outline's points.
    public static let maxPoints = 64
    /// Fixes less accurate than this (metres) are left out.
    public static let maxAccuracyM = 35.0
    /// RidesScreen.THUMBS keeps this many outlines.
    public static let cacheSize = 96

    /// RouteThumb's drawing, in dp (Ui.dp): the square, its corner, the inset, the stroke, a lone fix's dot and the
    /// placeholder glyph.
    public static let width = 52.0, height = 40.0, corner = 9.0, inset = 7.0, stroke = 2.2, dot = 2.5, glyph = 18.0
    /// The row: the thumbnail, then the words 12 dp after it.
    public static let wordsGap = 12.0

    /// RidesScreen.readThumb(file): the outline, or empty when the ride has no GPS route (or its journal can't be read).
    public static func read(_ url: URL) -> [Float] {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        guard let attributes, (attributes[.type] as? FileAttributeType) == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.int64Value, size <= maxBytes,
              let data = try? Data(contentsOf: url) else { return [] }
        return outline(String(decoding: data, as: UTF8.self))
    }

    /// The outline of a journal's text (readThumb after the file checks).
    public static func outline(_ journal: String) -> [Float] {
        var fixes: [(lat: Double, lon: Double)] = []
        for raw in journal.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }) {
            guard raw.hasPrefix("GPS,") else { continue }
            let v = raw.split(separator: ",", omittingEmptySubsequences: false)
            guard v.count >= 6, let lat = javaDouble(v[3]), let lon = javaDouble(v[4]), let accuracy = javaDouble(v[5]) else { continue }
            if lat.isNaN || lon.isNaN || abs(lat) > 90 || abs(lon) > 180 || !(accuracy >= 0 && accuracy <= maxAccuracyM) { continue }
            fixes.append((lat, lon))
        }
        if fixes.isEmpty { return [] }
        let count = Swift.min(maxPoints, fixes.count)
        var latitude = 0.0
        for fix in fixes { latitude += fix.lat }
        latitude /= Double(fixes.count)
        // Math.toRadians and Math.cos, as Java computes them.
        let cosine = Swift.max(0.05, FdLibm.cos(latitude * 0.017453292519943295))
        var xs = [Double](repeating: 0, count: count), ys = [Double](repeating: 0, count: count)
        var minX = Double.greatestFiniteMagnitude, maxX = -Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        for i in 0..<count {
            let index = count <= 1 ? 0 : Int(Int64(i) * Int64(fixes.count - 1) / Int64(count - 1))
            let fix = fixes[index]
            xs[i] = fix.lon * cosine
            ys[i] = -fix.lat
            minX = Swift.min(minX, xs[i]); maxX = Swift.max(maxX, xs[i])
            minY = Swift.min(minY, ys[i]); maxY = Swift.max(maxY, ys[i])
        }
        let span = Swift.max(maxX - minX, maxY - minY)
        var result = [Float](repeating: 0, count: 2 + 2 * count)
        if span < 1e-7 { return result }
        result[0] = Float((maxX - minX) / span)
        result[1] = Float((maxY - minY) / span)
        for i in 0..<count {
            result[2 + 2 * i] = Float((xs[i] - minX) / span)
            result[3 + 2 * i] = Float((ys[i] - minY) / span)
        }
        return result
    }

    /// What RouteThumb draws for an outline in a box of this size: nothing but the placeholder glyph (no route), one dot
    /// (a single fix, or a route that never moved), or a line through the points. Positions are in the box's own units.
    public enum Drawing: Equatable {
        case placeholder
        case dot(x: Double, y: Double)
        case line([(x: Double, y: Double)])

        public static func == (a: Drawing, b: Drawing) -> Bool {
            switch (a, b) {
            case (.placeholder, .placeholder): return true
            case let (.dot(ax, ay), .dot(bx, by)): return ax == bx && ay == by
            case let (.line(p), .line(q)): return p.count == q.count && zip(p, q).allSatisfy { $0.x == $1.x && $0.y == $1.y }
            default: return false
            }
        }
    }

    /// RouteThumb.onDraw's geometry: the outline fitted inside the inset, centred (in floats, as Android draws it).
    public static func drawing(_ route: [Float], width: Double, height: Double, inset: Double) -> Drawing {
        if route.count < 4 { return .placeholder }
        let pad = Float(inset)
        let w: Float = Float(width) - 2 * pad, h: Float = Float(height) - 2 * pad
        let rw = route[0], rh = route[1]
        var scale: Float = Swift.min(w / Swift.max(Float(1e-4), rw), h / Swift.max(Float(1e-4), rh))
        if rw < Float(1e-4) && rh < Float(1e-4) { scale = 0 }
        let ox: Float = pad + (w - rw * scale) / 2, oy: Float = pad + (h - rh * scale) / 2
        func point(_ i: Int) -> (x: Double, y: Double) {
            let x: Float = ox + route[i] * scale, y: Float = oy + route[i + 1] * scale
            return (Double(x), Double(y))
        }
        if route.count == 4 || scale == 0 { let p = point(2); return .dot(x: p.x, y: p.y) }
        var points: [(x: Double, y: Double)] = []
        var i = 2
        while i + 1 < route.count { points.append(point(i)); i += 2 }
        return .line(points)
    }

    /// Double.parseDouble on a journal field: surrounding spaces and control characters trimmed, an optional d/f suffix.
    static func javaDouble(_ field: Substring) -> Double? {
        var text = field.trimmingCharacters(in: CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(32)))
        if let last = text.last, "dDfF".contains(last), text.count > 1 { text.removeLast() }
        // Swift also reads "inf" and "nan" in any case; Java reads only "Infinity" and "NaN".
        if text.lowercased().hasPrefix("inf") || text.lowercased().hasPrefix("+inf") || text.lowercased().hasPrefix("-inf") {
            guard text.hasSuffix("Infinity") else { return nil }
        }
        return Double(text)
    }

    /// RidesScreen.bytes: a file's size, or a folder's files' sizes added up, at most four folders deep.
    public static func bytes(_ url: URL, depth: Int = 0) -> Int64 {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { return 0 }
        if !isFolder.boolValue {
            return ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        }
        guard depth <= 3, let children = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) else { return 0 }
        var total: Int64 = 0
        for child in children { total += bytes(child, depth: depth + 1) }
        return total
    }
}
