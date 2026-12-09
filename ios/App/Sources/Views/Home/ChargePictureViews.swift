// The charging picture in Clean Home's charging stage (Android's ChargePicture, the contributor's charging pictures of
// 14 Nov 2026 on #383): the animated wire picture for a model in ChargeWireModels (ChargeWireView: the cut-out scooter
// with its battery bay's dark panel, the cells and the grey cable, and green pulses running down the cable that light
// the cells when they land) or the still folded picture for a model in ChargeFolded (ChargeFoldedView). Every other model
// keeps its photo. The geometry, the pulses, the comets and the shade's maths are VoltKit's ports (ChargeWire.swift,
// ChargingFit.swift); this only draws them. Lengths are points (Android's pixels at a density of 1).

import SwiftUI
import UIKit
import VoltKit

/// Which picture a photo key has (ChargePicture.create): the animated wire, the folded still, or none.
enum ChargePictureKind: Equatable {
    case wire(String), folded(String)

    /// The picture for this photo key, nil when the model keeps its photo or its cut-out can't be read.
    static func forKey(_ key: String?) -> ChargePictureKind? {
        #if DEBUG
        let key = ChargePictureTour.key ?? key
        #endif
        if let m = ChargeWireModels.forKey(key, art: ScooterArt.bundled) {
            return ChargePictureAsset.image(m.key + "_charge", m.width, m.height) == nil ? nil : .wire(m.key)
        }
        if let m = ChargeFolded.forKey(key, art: ScooterArt.bundled) {
            return ChargePictureAsset.image(m.key + "_folded", m.width, m.height) == nil ? nil : .folded(m.key)
        }
        return nil
    }

    /// The percentage's shade over it (ChargePercentShade): the wire's halo, the folded picture's cut-off.
    var shade: Int {
        switch self {
        case .wire: return ChargePercentShade.HALO
        case .folded: return ChargePercentShade.CUTOFF
        }
    }

    /// The reference box's placement of the floor glow (ChargePicture.glowPlacement: under the UT5 MAX picture's tyres
    /// for every model).
    static func glow(width: CGFloat, floor: CGFloat, box: CGFloat) -> ChargeWireModels.Placement {
        ChargeWireModels.place(ChargeWireModels.UT5_MAX, Int(width.rounded(.down)), Float(floor), Float(box))
    }
}

#if DEBUG
/// Renders only (Android's ChargePictureValidation tour): the photo key whose picture shows, and a frozen moment of the
/// animation in seconds with the power its mode follows.
enum ChargePictureTour {
    static var key: String?
    static var seconds: Double?
    static var watts: Double?
}
#endif

/// The bundled cut-outs (ChargePicture.cut): decoded once at their own pixel size, nil when missing or of another size
/// than the table says. The last one asked for is kept.
enum ChargePictureAsset {
    private static var cachedName: String?
    private static var cached: CGImage?

    static func image(_ name: String, _ width: Int, _ height: Int) -> CGImage? {
        if name == cachedName, let cached { return cached }
        guard let path = Bundle.main.path(forResource: name, ofType: "webp"), let image = UIImage(contentsOfFile: path)?.cgImage,
              image.width == width, image.height == height else { return nil }
        cachedName = name
        cached = image
        return image
    }
}

/// ARGB (Android's colour ints) as a CGColor.
private func argbColor(_ argb: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((argb >> 16) & 0xFF) / 255, green: CGFloat((argb >> 8) & 0xFF) / 255, blue: CGFloat(argb & 0xFF) / 255,
            alpha: CGFloat((argb >> 24) & 0xFF) / 255)
}

private func rgbColor(_ rgb: UInt32, _ alpha: CGFloat = 1) -> CGColor { argbColor(0xFF00_0000 | rgb).copy(alpha: alpha)! }

/// ARGB pixels, unpremultiplied, as an image (ChargeWireComet.stampPixels, the shade's cut-off mask).
private func argbImage(_ pixels: [UInt32], _ width: Int, _ height: Int) -> CGImage? {
    guard width > 0, height > 0, pixels.count == width * height else { return nil }
    let data = pixels.withUnsafeBufferPointer { Data(buffer: $0) }
    guard let provider = CGDataProvider(data: data as CFData) else { return nil }
    let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.first.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info, provider: provider, decode: nil,
                   shouldInterpolate: true, intent: .defaultIntent)
}

// MARK: - The picture in the stage

/// The picture's layers over the stage: a view as wide as the stage plus the room to the screen's right edge (the wire's
/// cable runs off it) and `margin` above and below it, the stage's top-left `margin` down from the view's.
struct ChargePictureLayer: UIViewRepresentable {
    let kind: ChargePictureKind
    /// The stage's width, where the tyres stand in it, and the reference box's height (ChargePictureFit.Fit.box).
    let width: CGFloat
    let floor: CGFloat
    let box: CGFloat
    /// The screen's right edge in the stage's points (NaN: none known).
    let edge: CGFloat
    let margin: CGFloat
    let watts: Double?
    let running: Bool
    let dark: Bool
    /// Plug in's cable, dash and bay light (the wire picture only; at rest, none).
    var arrival = ChargeArrival.rest

    func makeUIView(context: Context) -> ChargePictureUIView { ChargePictureUIView() }

    func updateUIView(_ view: ChargePictureUIView, context: Context) {
        view.configure(kind: kind, width: width, floor: floor, box: box, edge: edge, margin: margin, watts: watts, running: running,
                       dark: dark, arrival: arrival)
    }

    /// Where the picture draws in the stage (ChargePicture.bounds): the wire's cut-out or the folded still, nil when it
    /// has no room.
    static func bounds(_ kind: ChargePictureKind, width: CGFloat, floor: CGFloat, box: CGFloat) -> CGRect? {
        switch kind {
        case .wire(let key):
            guard let model = ChargeWireModels.forKey(key, art: ScooterArt.bundled) else { return nil }
            let at = ChargeWireModels.place(model, Int(width.rounded(.down)), Float(floor), Float(box))
            let s = CGFloat(at.scale)
            return s > 0 ? CGRect(x: CGFloat(at.left), y: CGFloat(at.top), width: CGFloat(model.width) * s, height: CGFloat(model.height) * s) : nil
        case .folded(let key):
            guard let model = ChargeFolded.forKey(key, art: ScooterArt.bundled) else { return nil }
            let widthBox = CGFloat(ChargePictureFit.widthBox(Float(width)))
            let at = ChargeFolded.place(model, Int(width.rounded(.down)), Float(floor), widthBox <= 0 ? 0 : Float(box / widthBox))
            let s = CGFloat(at.scale)
            return s > 0 ? CGRect(x: CGFloat(at.left), y: CGFloat(at.top), width: CGFloat(model.width) * s, height: CGFloat(model.height) * s) : nil
        }
    }
}

/// Holds the current picture's drawing (the wire's or the folded one's) and swaps it when the model changes.
final class ChargePictureUIView: UIView {
    private var kind: ChargePictureKind?
    private var wire: ChargeWireDrawing?
    private let rest = UIImageView()
    private let live = ChargeLiveView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        backgroundColor = .clear
        rest.contentMode = .topLeft
        addSubview(rest)
        live.backgroundColor = .clear
        live.isOpaque = false
        addSubview(live)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        live.frame = bounds
        maskCable()
    }

    /// Plug in's cable past the cut-out hidden where it has not been drawn in yet: a band cut out of the still picture
    /// (the live layer clips its own drawing the same way).
    private func maskCable() {
        // Each frame's band at once: Core Animation's implicit path animation made the cable lag, then snap in (#802 r1).
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let wire, let band = wire.plugBand(layerWidth: bounds.width) else {
            if rest.layer.mask != nil { rest.layer.mask = nil }
            return
        }
        let mask = (rest.layer.mask as? CAShapeLayer) ?? CAShapeLayer()
        let local = rest.bounds.insetBy(dx: -4, dy: -4)
        let path = CGMutablePath()
        path.addRect(local)
        path.addRect(CGRect(x: band.lowerBound - rest.frame.minX, y: local.minY, width: band.upperBound - band.lowerBound, height: local.height))
        mask.frame = rest.bounds
        mask.fillRule = .evenOdd
        mask.path = path
        rest.layer.mask = mask
    }

    func configure(kind: ChargePictureKind, width: CGFloat, floor: CGFloat, box: CGFloat, edge: CGFloat, margin: CGFloat,
                   watts: Double?, running: Bool, dark: Bool, arrival: ChargeArrival = .rest) {
        if kind != self.kind || (wire.map { $0.dark != dark } ?? false) {
            self.kind = kind
            wire = nil
            if case .wire(let key) = kind, let model = ChargeWireModels.forKey(key, art: ScooterArt.bundled),
               let cut = ChargePictureAsset.image(key + "_charge", model.width, model.height) {
                wire = ChargeWireDrawing(model: model, cut: cut, dark: dark)
            }
            folded = nil
            rest.image = nil
        }
        // The display this view is on (the iPhone Duo's inner or outer), never UIScreen.main, which is always the outer.
        let scale = window?.windowScene?.screen.scale ?? traitCollection.displayScale
        switch kind {
        case .wire:
            guard let wire else { return }
            wire.watts = watts
            if wire.place(width: width, floor: floor, box: box, edge: edge) || rest.image == nil {
                if let baked = wire.bake(scale: scale) {
                    rest.image = UIImage(cgImage: baked.image, scale: scale, orientation: .up)
                    rest.frame = CGRect(x: baked.origin.x, y: baked.origin.y + margin, width: baked.size.width, height: baked.size.height)
                } else {
                    rest.image = nil
                }
            }
            wire.running = running && wire.placement.scale > 0
            let changed = wire.arrival != arrival
            wire.arrival = arrival
            live.draw = { [weak wire, weak self] ctx in
                ctx.translateBy(x: 0, y: margin)
                wire?.drawLive(ctx, layerWidth: self?.bounds.width ?? 0)
            }
            live.run(running && wire.placement.scale > 0)
            if changed {
                maskCable()
                live.setNeedsDisplay()
            }
        case .folded(let key):
            live.run(false)
            live.draw = nil
            guard let model = ChargeFolded.forKey(key, art: ScooterArt.bundled), let cut = ChargePictureAsset.image(key + "_folded", model.width, model.height) else { return }
            // It grows and shrinks with the reference box (ChargePictureFit), from 80% of the width at full size.
            let widthBox = CGFloat(ChargePictureFit.widthBox(Float(width)))
            let at = ChargeFolded.place(model, Int(width.rounded(.down)), Float(floor), widthBox <= 0 ? 0 : Float(box / widthBox))
            let key = FoldedKey(name: key, scale: at.scale, left: at.left, top: at.top, screen: scale)
            if key != folded {
                folded = key
                let s = CGFloat(at.scale)
                guard s > 0 else { rest.image = nil; return }
                let frame = CGRect(x: CGFloat(at.left), y: CGFloat(at.top), width: CGFloat(model.width) * s, height: CGFloat(model.height) * s)
                let format = UIGraphicsImageRendererFormat()
                format.scale = scale
                format.opaque = false
                let image = UIGraphicsImageRenderer(size: frame.size, format: format).image { r in
                    let ctx = r.cgContext
                    ctx.interpolationQuality = .high
                    ctx.translateBy(x: 0, y: frame.height)
                    ctx.scaleBy(x: 1, y: -1)
                    ctx.draw(cut, in: CGRect(origin: .zero, size: frame.size))
                }
                rest.image = image
                rest.frame = frame.offsetBy(dx: 0, dy: margin)
            }
        }
    }

    private struct FoldedKey: Equatable { let name: String; let scale, left, top: Float; let screen: CGFloat }
    private var folded: FoldedKey?
}

/// The layer redrawn each frame while the picture runs (CADisplayLink), or once for a frozen render. The link runs only
/// while it's wanted and the view is in a window: leaving the window invalidates it (#760 F05), and its target is a weak
/// proxy, so a view dropped by a rebuild is never kept alive by its link.
final class ChargeLiveView: UIView {
    var draw: ((CGContext) -> Void)?
    private var link: CADisplayLink?
    private var wanted = false

    func run(_ on: Bool) {
        wanted = on
        #if DEBUG
        if ChargePictureTour.seconds != nil { wanted = false; update(); setNeedsDisplay(); return }
        #endif
        update()
        // Stopped: one more draw clears the moving layer, leaving the still picture.
        if !on { setNeedsDisplay() }
    }

    /// Whether a link runs now (for tests).
    var linked: Bool { link != nil }

    private func update() {
        let should = wanted && window != nil
        if should == (link != nil) { return }
        if should {
            let link = CADisplayLink(target: LinkTarget(self), selector: #selector(LinkTarget.tick))
            link.add(to: .main, forMode: .common)
            self.link = link
        } else {
            link?.invalidate()
            link = nil
        }
    }

    fileprivate func tick() { setNeedsDisplay() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        update()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        draw?(ctx)
    }

    deinit { link?.invalidate() }

    private final class LinkTarget: NSObject {
        weak var view: ChargeLiveView?
        init(_ view: ChargeLiveView) { self.view = view }
        @objc func tick() { view?.tick() }
    }
}

// MARK: - The wire picture (ChargeWireView)

/// The animated picture's drawing: the resting picture baked once per placement, the lit cells, the pack's bloom and the
/// pulses' comets each frame. Everything is drawn in the cut-out's pixels through one scale and offset (the placement).
final class ChargeWireDrawing: ChargeWireCometSink {
    let model: ChargeWireModels.Model
    let dark: Bool
    private let cut: CGImage
    private var wire: ChargeWire
    private(set) var placement: ChargeWireModels.Placement
    var watts: Double?
    /// The pulses run (charging on screen, motion allowed). At rest the live layer draws nothing: the still picture
    /// (ChargeWireView.drawLive), and a later start begins the animation afresh (ChargeWireView.start).
    var running = false { didSet { if !running { started = false } } }
    private var width: CGFloat = -1, floor: CGFloat = -1, box: CGFloat = -1, edge: CGFloat = .nan
    /// The cable's fade along x in cut-out pixels (both infinite: it runs off the edge).
    private var fadeStart = Double.infinity, fadeEnd = Double.infinity
    private var clock = ChargeWirePulses.Clock()
    private var started = false
    private var schedule = ChargeWirePulses.Schedule()
    private var state = ChargeWirePulses.State()
    private var levels = [Float](repeating: 0, count: ChargeWire.HALF_COLUMNS)
    private let comets: ChargeWireComet
    private var stamps: [CGImage?]
    private let green: UInt32, cableEdge: UInt32, cableCore: UInt32
    /// The cells' indices by half-pitch column, and each lit column baked at the screen's scale with its place.
    private var byColumn: [[Int]] = []
    private var lit: [(image: CGImage, rect: CGRect)?] = []
    private var litScale: CGFloat = 0
    /// The scale the resting picture was last baked at (the view's display's), for a context that gives none.
    private var bakedScale: CGFloat = 2
    private static let RING: CGFloat = 2.2, STAMP_PX = 96
    /// Plug in's cable, dash and bay light (ChargeWireView.arrival); at rest, none.
    var arrival = ChargeArrival.rest
    private let dashColor: UInt32

    init(model: ChargeWireModels.Model, cut: CGImage, dark: Bool) {
        self.model = model
        self.cut = cut
        self.dark = dark
        wire = ChargeWire(model)
        placement = ChargeWireModels.place(model, 0, 0, 0)
        green = dark ? 0xFF5F_CB7E : 0xFF1E_8A47
        cableEdge = dark ? 0xFFB0_B1AE : 0xFF8C_8E89
        cableCore = dark ? 0xFFCB_CBC9 : 0xFFA5_A7A2
        let white: UInt32 = 0xFFFF_FFFF
        dashColor = dark ? 0xFFD6_FBE0 : ChargeWireComet.mix(green, white, 0.6)
        comets = ChargeWireComet(cableWidth: Float(model.cableWidth), glowGreen: green,
                                 litCable: dark ? 0xFF79_DB95 : ChargeWireComet.mix(green, white, 0.15),
                                 bodyHead: dark ? 0xFFD6_FBE0 : ChargeWireComet.mix(green, white, 0.6),
                                 bodyTail: dark ? 0xFF9B_E8B2 : ChargeWireComet.mix(green, white, 0.3),
                                 core: dark ? 0xFFF4_FFF6 : ChargeWireComet.mix(green, white, 0.85),
                                 glowShare: dark ? 1 : 0.7)
        stamps = comets.layers.map { layer in
            layer.glow ? argbImage(ChargeWireComet.stampPixels(layer, layer.colors[0], Self.STAMP_PX), Self.STAMP_PX, Self.STAMP_PX) : nil
        }
        byColumn = (0..<ChargeWire.HALF_COLUMNS).map { c in (0..<wire.cellCount).filter { wire.cellColumn[$0] == c } }
    }

    /// Places the picture in a stage `width` wide with its tyres at `floor`, the reference box `box` tall, the screen's
    /// edge at `edge`; true when anything changed (the resting picture is baked again).
    func place(width: CGFloat, floor: CGFloat, box: CGFloat, edge: CGFloat) -> Bool {
        let same = width == self.width && floor == self.floor && box == self.box && (edge == self.edge || edge.isNaN && self.edge.isNaN)
        if same { return false }
        self.width = width; self.floor = floor; self.box = box; self.edge = edge
        placement = ChargeWireModels.place(model, Int(width.rounded(.down)), Float(floor), Float(box))
        let place = placement
        lit = []
        let s = Double(place.scale)
        guard s > 0 else { return true }
        // Where the cable ends (ChargePictureFit.cableEnd): off the screen's edge, or faded out a short way past the picture.
        let pictureRight = Double(place.left) + Double(model.width) * s
        let ends = ChargePictureFit.cableEnd(Float(pictureRight), Float(edge), 1)
        fadeStart = ends.0.isInfinite ? .infinity : (Double(ends.0) - Double(place.left)) / s
        fadeEnd = ends.1.isInfinite ? .infinity : (Double(ends.1) - Double(place.left)) / s
        // The run: past the edge by 40 points, or past the fade's end.
        let reach = fadeEnd.isInfinite ? (edge.isNaN ? ChargeWire.EXT : (Double(edge) - Double(place.left)) / s - Double(model.width) + 40 / s)
            : fadeEnd - Double(model.width) + 2 / s
        if abs(reach - wire.ext) > 4 { wire = ChargeWire(model, ext: reach) }
        return true
    }

    struct Baked { let image: CGImage; let origin: CGPoint; let size: CGSize }

    /// The resting picture as one image at the screen's scale: the cut-out, the dark panel, the unlit cells and the grey
    /// cable to its end, fading out there where it does not run off the screen.
    func bake(scale: CGFloat) -> Baked? {
        if scale > 0 { bakedScale = scale }
        let place = placement
        let s = CGFloat(place.scale)
        guard s > 0 else { return nil }
        let end = wire.point(wire.length)
        let endX = CGFloat(place.left) + CGFloat(end.0) * s, endY = CGFloat(place.top) + CGFloat(end.1) * s
        let pad = (CGFloat(model.cableWidth) * s).rounded(.up) + 2
        let left = CGFloat(place.left).rounded(.down) - 2, top = CGFloat(place.top).rounded(.down) - 2
        let right = max(CGFloat(place.left) + CGFloat(model.width) * s, endX).rounded(.up) + 2
        let bottom = max(CGFloat(place.top) + CGFloat(model.height) * s, endY + pad).rounded(.up) + 2
        guard right > left, bottom > top else { return nil }
        let size = CGSize(width: right - left, height: bottom - top)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { r in
            let ctx = r.cgContext
            ctx.translateBy(x: CGFloat(place.left) - left, y: CGFloat(place.top) - top)
            // The cut-out, averaged down (high-quality filtering), its rows the right way up.
            ctx.saveGState()
            ctx.interpolationQuality = .high
            let drawn = CGRect(x: 0, y: 0, width: CGFloat(model.width) * s, height: CGFloat(model.height) * s)
            ctx.translateBy(x: 0, y: drawn.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(cut, in: drawn)
            ctx.restoreGState()
            ctx.scaleBy(x: s, y: s)
            ctx.addPath(panelPath())
            ctx.setFillColor(rgbColor(0x1C1D1B))
            ctx.fillPath()
            drawCells(ctx)
            // The grey cable over the cut-out's own, along the same centre line, then on to its end.
            ctx.setLineJoin(.round)
            ctx.setLineCap(.butt)
            ctx.addPath(cablePath(from: wire.cableStart, to: wire.length))
            ctx.setStrokeColor(argbColor(cableEdge))
            ctx.setLineWidth(CGFloat(model.cableWidth))
            ctx.strokePath()
            ctx.addPath(cablePath(from: wire.cableStart, to: wire.length))
            ctx.setStrokeColor(argbColor(cableCore))
            ctx.setLineWidth(CGFloat(model.cableWidth) * 0.45)
            ctx.strokePath()
            if !fadeEnd.isInfinite {
                // Past the picture (only the cable is there): erased smoothly from fadeStart to fadeEnd.
                let mid = (fadeStart + fadeEnd) / 2
                let middle = CGFloat(1 - ChargeWireComet.fadeAt(mid, fadeStart, fadeEnd))
                let colors = [rgbColor(0, 0), rgbColor(0, middle), rgbColor(0, 1)] as CFArray
                if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: nil) {
                    ctx.saveGState()
                    ctx.setBlendMode(.destinationOut)
                    let far = (right - CGFloat(place.left)) / s + 10
                    ctx.clip(to: CGRect(x: CGFloat(fadeStart), y: -CGFloat(model.height), width: far - CGFloat(fadeStart), height: CGFloat(model.height) * 3))
                    ctx.drawLinearGradient(gradient, start: CGPoint(x: fadeStart, y: 0), end: CGPoint(x: fadeEnd, y: 0),
                                           options: [.drawsAfterEndLocation])
                    ctx.restoreGState()
                }
            }
        }
        guard let cg = image.cgImage else { return nil }
        return Baked(image: cg, origin: CGPoint(x: left, y: top), size: size)
    }

    /// The panel: its top, right and bottom straight with small round corners, its left edge leaning.
    private func panelPath() -> CGPath {
        let w = wire
        let top = w.panelTop(), bottom = w.panelBottom(), right = w.panelRight(), r = model.panelRadius
        let p = CGMutablePath()
        p.move(to: CGPoint(x: w.panelLeft(top) + r, y: top))
        p.addLine(to: CGPoint(x: right - r, y: top))
        p.addQuadCurve(to: CGPoint(x: right, y: top + r), control: CGPoint(x: right, y: top))
        p.addLine(to: CGPoint(x: right, y: bottom - r))
        p.addQuadCurve(to: CGPoint(x: right - r, y: bottom), control: CGPoint(x: right, y: bottom))
        p.addLine(to: CGPoint(x: w.panelLeft(bottom) + r, y: bottom))
        p.addQuadCurve(to: CGPoint(x: w.panelLeft(bottom - r), y: bottom - r), control: CGPoint(x: w.panelLeft(bottom), y: bottom))
        p.addLine(to: CGPoint(x: w.panelLeft(top + r), y: top + r))
        p.addQuadCurve(to: CGPoint(x: w.panelLeft(top) + r, y: top), control: CGPoint(x: w.panelLeft(top), y: top))
        p.closeSubpath()
        return p
    }

    /// The cable's centre line from arc length s0 to s1 (ChargeWireView.stretch), in cut-out pixels.
    private func cablePath(from s0: Double, to s1: Double) -> CGPath {
        let w = wire
        let p = CGMutablePath()
        let a = w.point(s0)
        p.move(to: CGPoint(x: CGFloat(a.0), y: CGFloat(a.1)))
        var i = w.after(s0)
        while i < w.count && Double(i) * w.step < s1 {
            p.addLine(to: CGPoint(x: CGFloat(w.xs[i]), y: CGFloat(w.ys[i])))
            i += 1
        }
        let b = w.point(s1)
        p.addLine(to: CGPoint(x: CGFloat(b.0), y: CGFloat(b.1)))
        return p
    }

    private func gradient(_ colors: [UInt32], _ stops: [CGFloat]?) -> CGGradient? {
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors.map { rgbColor($0) } as CFArray, locations: stops)
    }

    /// The unlit cells: a cylinder's wall under each top, then the top, its raised inner ring and a soft highlight.
    private func drawCells(_ ctx: CGContext) {
        let w = wire
        let rx = CGFloat(w.rx), ry = CGFloat(w.ry), wall = CGFloat(w.wall)
        let topGradient = gradient([0xD9DBD6, 0xBFC1BC, 0xA4A6A1], [0, 0.55, 1])
        let wallGradient = gradient([0x7D7F7A, 0x4E504C], nil)
        for i in 0..<w.cellCount {
            let cx = CGFloat(w.cellX[i]), cy = CGFloat(w.cellY[i])
            if let wallGradient {
                ctx.saveGState()
                ctx.clip(to: CGRect(x: cx - rx, y: cy, width: 2 * rx, height: wall))
                ctx.drawLinearGradient(wallGradient, start: CGPoint(x: 0, y: cy), end: CGPoint(x: 0, y: cy + wall), options: [])
                ctx.restoreGState()
            }
            ctx.setFillColor(rgbColor(0x4A4C48))
            ctx.fillEllipse(in: CGRect(x: cx - rx, y: cy + wall - ry, width: 2 * rx, height: 2 * ry))
            if let topGradient {
                ctx.saveGState()
                ctx.addEllipse(in: CGRect(x: cx - rx, y: cy - ry, width: 2 * rx, height: 2 * ry))
                ctx.clip()
                ctx.drawLinearGradient(topGradient, start: CGPoint(x: 0, y: cy - ry), end: CGPoint(x: 0, y: cy + ry),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                ctx.restoreGState()
            }
            ctx.setLineWidth(Self.RING)
            ctx.setStrokeColor(rgbColor(0xEEF0EB, 140.0 / 255))
            ctx.strokeEllipse(in: CGRect(x: cx - rx * 0.72, y: cy + 0.35 - ry * 0.72, width: 2 * rx * 0.72, height: 2 * ry * 0.72))
            ctx.setStrokeColor(rgbColor(0x8A8C87))
            ctx.strokeEllipse(in: CGRect(x: cx - rx * 0.72, y: cy - ry * 0.72, width: 2 * rx * 0.72, height: 2 * ry * 0.72))
            ctx.setFillColor(rgbColor(0xFFFFFF, 56.0 / 255))
            ctx.fillEllipse(in: CGRect(x: cx - rx * 0.25 - rx * 0.45, y: cy - ry * 0.45 - ry * 0.28, width: 2 * rx * 0.45, height: 2 * ry * 0.28))
        }
    }

    /// Each half-pitch column's cells lit in full, baked at the screen's scale with where it goes in the stage.
    private func bakeLit(scale: CGFloat) {
        let place = placement
        let s = CGFloat(place.scale)
        let w = wire
        let rx = CGFloat(w.rx), ry = CGFloat(w.ry)
        let litGradient = gradient([0xF6FFF8, 0xC9F5D6, 0x8EE0A7], [0, 0.55, 1])
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        lit = byColumn.map { cells -> (image: CGImage, rect: CGRect)? in
            guard !cells.isEmpty, s > 0 else { return nil }
            let x0 = cells.map { CGFloat(w.cellX[$0]) - rx }.min()!, x1 = cells.map { CGFloat(w.cellX[$0]) + rx }.max()!
            let y0 = cells.map { CGFloat(w.cellY[$0]) - ry }.min()!, y1 = cells.map { CGFloat(w.cellY[$0]) + ry }.max()!
            let rect = CGRect(x: (CGFloat(place.left) + x0 * s).rounded(.down) - 1, y: (CGFloat(place.top) + y0 * s).rounded(.down) - 1,
                              width: 0, height: 0)
            let far = CGPoint(x: (CGFloat(place.left) + x1 * s).rounded(.up) + 1, y: (CGFloat(place.top) + y1 * s).rounded(.up) + 1)
            let box = CGRect(x: rect.minX, y: rect.minY, width: far.x - rect.minX, height: far.y - rect.minY)
            let image = UIGraphicsImageRenderer(size: box.size, format: format).image { r in
                let ctx = r.cgContext
                ctx.translateBy(x: CGFloat(place.left) - box.minX, y: CGFloat(place.top) - box.minY)
                ctx.scaleBy(x: s, y: s)
                for i in cells {
                    let cx = CGFloat(w.cellX[i]), cy = CGFloat(w.cellY[i])
                    if let litGradient {
                        ctx.saveGState()
                        ctx.addEllipse(in: CGRect(x: cx - rx, y: cy - ry, width: 2 * rx, height: 2 * ry))
                        ctx.clip()
                        ctx.drawLinearGradient(litGradient, start: CGPoint(x: 0, y: cy - ry), end: CGPoint(x: 0, y: cy + ry),
                                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                        ctx.restoreGState()
                    }
                    let ring = CGRect(x: cx - rx * 0.72, y: cy - ry * 0.72, width: 2 * rx * 0.72, height: 2 * ry * 0.72)
                    ctx.setLineWidth(Self.RING * 1.2)
                    ctx.setStrokeColor(rgbColor(0x3FB866))
                    ctx.strokeEllipse(in: ring)
                    ctx.setLineWidth(Self.RING * 0.6)
                    ctx.setStrokeColor(rgbColor(0xF4FFF6, 0.8))
                    ctx.strokeEllipse(in: ring)
                }
            }
            guard let cg = image.cgImage else { return nil }
            return (cg, box)
        }
        litScale = scale
    }

    // MARK: each frame

    private weak var drawing: CGContext?

    /// The cable's band past the cut-out not drawn in yet (ChargeWireView.clipPlug), in the stage's points; nil when all of
    /// it shows. `layerWidth` is the picture's layer's width (its right edge when no screen edge is known).
    func plugBand(layerWidth: CGFloat) -> ClosedRange<CGFloat>? {
        guard arrival.plug < 1 else { return nil }
        let s = CGFloat(placement.scale)
        guard s > 0 else { return nil }
        let cutRight = CGFloat(placement.left) + CGFloat(model.width) * s
        var far = !fadeEnd.isInfinite ? CGFloat(placement.left) + CGFloat(fadeEnd) * s : edge.isNaN ? layerWidth : max(edge, layerWidth)
        far = max(far, cutRight) + 4
        let reached = cutRight + CGFloat(1 - max(0, arrival.plug)) * (far - cutRight)
        return cutRight...max(cutRight, reached)
    }

    /// The live layer: the pulses while they run (or a frozen moment), then Plug in's bay light and dash, all clipped where
    /// the cable has not been drawn in yet (ChargeWireView.drawLive).
    func drawLive(_ ctx: CGContext, layerWidth: CGFloat) {
        guard placement.scale > 0 else { return }
        #if DEBUG
        let frozen = ChargePictureTour.seconds != nil
        #else
        let frozen = false
        #endif
        let arriving = arrival.fill > 0.001 || arrival.charge != nil
        guard frozen || running || arriving else { return }
        ctx.saveGState()
        if let band = plugBand(layerWidth: layerWidth) {
            let path = CGMutablePath()
            path.addRect(CGRect(x: -100_000, y: -100_000, width: 200_000, height: 200_000))
            path.addRect(CGRect(x: band.lowerBound, y: -100_000, width: band.upperBound - band.lowerBound, height: 200_000))
            ctx.addPath(path)
            ctx.clip(using: .evenOdd)
        }
        if frozen || running { drawPulses(ctx) }
        drawArrival(ctx)
        ctx.restoreGState()
    }

    /// Each lit column at its light (0 to 1), baked at the context's scale.
    private func drawColumns(_ ctx: CGContext, _ light: (Int) -> Float) {
        let screen = ctx.ctm.a > 0 ? max(1, ctx.ctm.a) : bakedScale
        if lit.isEmpty || litScale != screen { bakeLit(scale: screen) }
        for c in 0..<min(lit.count, ChargeWire.HALF_COLUMNS) {
            let level = light(c)
            guard level > 0.004, let strip = lit[c] else { continue }
            ctx.saveGState()
            ctx.setAlpha(CGFloat(min(1, level)))
            ctx.translateBy(x: strip.rect.minX, y: strip.rect.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(strip.image, in: CGRect(origin: .zero, size: strip.rect.size))
            ctx.restoreGState()
        }
    }

    /// The bay lit up to the arrival's share (whole columns, the last one partly) and a dash running in along the cable.
    private func drawArrival(_ ctx: CGContext) {
        let place = placement
        let s = CGFloat(place.scale)
        if arrival.fill > 0.001 {
            let litColumns = Float(arrival.fill) * Float(ChargeWire.HALF_COLUMNS)
            drawColumns(ctx) { c in max(0, min(1, litColumns - Float(c))) }
        }
        guard let charge = arrival.charge, charge > 0, charge < 1 else { return }
        let w = wire
        let run = w.length - w.cableStart
        let head = w.length - charge * run, tail = Swift.min(head + Swift.max(30, run * 0.22), w.length)
        let path = cablePath(from: Swift.max(w.cableStart, head), to: tail)
        ctx.saveGState()
        ctx.translateBy(x: CGFloat(place.left), y: CGFloat(place.top))
        ctx.scaleBy(x: s, y: s)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.addPath(path)
        ctx.setStrokeColor(rgbColor(green & 0xFF_FFFF, 110.0 / 255))
        ctx.setLineWidth(CGFloat(model.cableWidth) * 2.6)
        ctx.strokePath()
        ctx.addPath(path)
        ctx.setStrokeColor(argbColor(dashColor))
        ctx.setLineWidth(CGFloat(model.cableWidth) * 0.8)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// The lit columns at their light, the pack's bloom and the pulses' comets at the animation's time now.
    private func drawPulses(_ ctx: CGContext) {
        let place = placement
        let s = CGFloat(place.scale)
        let t: Double
        let mode: ChargeWirePulses.Mode
        #if DEBUG
        let frozen = ChargePictureTour.seconds
        #else
        let frozen: Double? = nil
        #endif
        if let frozen {
            // A frozen moment: the mode for its power alone, from time 0 (as ChargePictureValidation draws it).
            t = frozen
            #if DEBUG
            mode = ChargeWirePulses.mode(ChargePictureTour.watts ?? watts)
            #else
            mode = ChargeWirePulses.mode(watts)
            #endif
            ChargeWirePulses.state(t, mode, &state)
        } else {
            let now = Int64(CACurrentMediaTime() * 1000)
            if !started { started = true; schedule.reset(); clock.start(now, 1) }
            t = clock.seconds(now)
            mode = schedule.follow(watts, t)
            schedule.state(t, &state)
        }
        let energy = ChargeWirePulses.cells(state, mode, &levels)
        let shown = levels
        drawColumns(ctx) { c in c < shown.count ? shown[c] : 0 }
        ctx.saveGState()
        ctx.translateBy(x: CGFloat(place.left), y: CGFloat(place.top))
        ctx.scaleBy(x: s, y: s)
        if energy > 0.004 {
            // The pack's green bloom: the prototype's ellipse over the cells blurred, as one soft radial fade.
            let box = model.cells
            let bx = CGFloat((box[2] - box[0]) * 0.55 + 39), by = CGFloat((box[3] - box[1]) * 0.62 + 39)
            let colors = [rgbColor(green & 0xFFFFFF), rgbColor(green & 0xFFFFFF, 150.0 / 255), rgbColor(green & 0xFFFFFF, 0)] as CFArray
            if let bloom = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 0.55, 1]) {
                ctx.saveGState()
                ctx.translateBy(x: CGFloat((box[0] + box[2]) / 2), y: CGFloat((box[1] + box[3]) / 2))
                ctx.scaleBy(x: 1, y: by / bx)
                ctx.setAlpha(CGFloat((0.32 * energy * 255).rounded()) / 255)
                ctx.drawRadialGradient(bloom, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: bx, options: [])
                ctx.restoreGState()
            }
        }
        ctx.setLineJoin(.round)
        ctx.setLineCap(.butt)
        drawing = ctx
        comets.draw(wire, state, mode, fadeStart, fadeEnd, self)
        drawing = nil
        ctx.restoreGState()
    }

    func piece(_ s0: Double, _ s1: Double, _ argb: UInt32, _ width: Float) {
        guard let ctx = drawing else { return }
        ctx.addPath(cablePath(from: s0, to: s1))
        ctx.setStrokeColor(argbColor(argb))
        ctx.setLineWidth(CGFloat(width))
        ctx.strokePath()
    }

    func cap(_ s: Double, _ argb: UInt32, _ radius: Float) {
        guard let ctx = drawing else { return }
        let f = wire.point(s), ahead = wire.point(Swift.min(wire.length, s + 2))
        let angle = atan2(CGFloat(f.1 - ahead.1), CGFloat(f.0 - ahead.0))
        let centre = CGPoint(x: CGFloat(f.0), y: CGFloat(f.1))
        ctx.move(to: centre)
        ctx.addArc(center: centre, radius: CGFloat(radius), startAngle: angle - .pi / 2, endAngle: angle + .pi / 2, clockwise: false)
        ctx.closePath()
        ctx.setFillColor(argbColor(argb))
        ctx.fillPath()
    }

    func glow(_ s: Double, _ layer: Int, _ alpha: Float) {
        guard let ctx = drawing, layer < stamps.count, let stamp = stamps[layer] else { return }
        let p = wire.point(s)
        let r = CGFloat(comets.layers[layer].radius)
        ctx.saveGState()
        ctx.setAlpha(CGFloat(max(0, min(255, (255 * alpha).rounded()))) / 255)
        ctx.draw(stamp, in: CGRect(x: CGFloat(p.0) - r, y: CGFloat(p.1) - r, width: 2 * r, height: 2 * r))
        ctx.restoreGState()
    }
}

// MARK: - The floor glow and the percentage's shade

/// The red glow on the floor under the picture's tyres or the photo's wheels (DashboardScreen's drawCleanGlow): a soft
/// ellipse of the accent, `alpha` strong.
struct ChargeFloorGlow: View {
    let centre: CGPoint
    let rx: CGFloat
    let ry: CGFloat
    let alpha: CGFloat
    let dark: Bool

    var body: some View {
        Canvas { ctx, _ in
            guard rx > 0, ry > 0, alpha > 0 else { return }
            let accent: UInt32 = dark ? 0xE32B2F : 0xD3252A
            let colors = [rgbColor(accent, (dark ? 140.0 : 90.0) / 255), rgbColor(accent, 0)]
            ctx.opacity = alpha
            ctx.translateBy(x: centre.x, y: centre.y)
            ctx.scaleBy(x: 1, y: ry / rx)
            let shading = GraphicsContext.Shading.radialGradient(Gradient(colors: colors.map { Color(cgColor: $0) }), center: .zero,
                                                                 startRadius: 0, endRadius: rx)
            ctx.fill(Path(ellipseIn: CGRect(x: -rx, y: -rx, width: 2 * rx, height: 2 * rx)), with: shading)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The shade behind the percentage over a charging picture (ChargePicture.Shade): the wire's halo (a radial fade, black on
/// the dark page, the page's own colour on the light one) or the folded picture's cut-off (a blurred rounded box of the
/// page's colour). The number's ink spans `left` to `right` with its baseline at `baseline` (the stage's points); `size`
/// is its text size and `em` what the shade reaches out by (ChargePictureFit.Fit.shadeSize).
struct ChargePercentShadeView: View {
    let kind: Int
    let left: CGFloat
    let right: CGFloat
    let baseline: CGFloat
    let size: CGFloat
    let em: CGFloat
    let dark: Bool

    var body: some View {
        Canvas { ctx, _ in
            let bg: UInt32 = dark ? 0x111211 : 0xF3F3F0
            let em = em > 0 ? em : size
            if kind == ChargePercentShade.HALO {
                let c = ChargePercentShade.halo(Float(left), Float(right), Float(baseline), Float(size), Float(em))
                let colour: UInt32 = dark ? 0x000000 : bg
                let a = ChargePercentShade.HALO_ALPHAS
                let colors = a.map { Color(cgColor: rgbColor(colour, CGFloat(($0 * 255).rounded()) / 255)) }
                let stops = zip(colors, ChargePercentShade.HALO_STOPS).map { Gradient.Stop(color: $0, location: CGFloat($1)) }
                let r = CGFloat(c[2])
                ctx.fill(Path(ellipseIn: CGRect(x: CGFloat(c[0]) - r, y: CGFloat(c[1]) - r, width: 2 * r, height: 2 * r)),
                         with: .radialGradient(Gradient(stops: stops), center: CGPoint(x: CGFloat(c[0]), y: CGFloat(c[1])),
                                               startRadius: 0, endRadius: r))
            } else if kind == ChargePercentShade.CUTOFF, let mask = ChargePercentShadeView.mask(left, right, baseline, size, em, bg) {
                ctx.draw(Image(decorative: mask.image, scale: 1), in: mask.rect)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static var cachedKey: [Float] = []
    private static var cachedImage: CGImage?

    /// The cut-off's blurred box (ChargePercentShade.cutoffMask) as an image of the page's colour and where it goes;
    /// made once per size and colour.
    static func mask(_ left: CGFloat, _ right: CGFloat, _ baseline: CGFloat, _ size: CGFloat, _ em: CGFloat, _ colour: UInt32)
        -> (image: CGImage, rect: CGRect)? {
        let reach = ChargePercentShade.cutoffReach(Float(em))
        let box = ChargePercentShade.cutoffBox(Float(left), Float(right), Float(baseline), Float(size), Float(em))
        let w = Int((box[2] - box[0] + 2 * reach).rounded(.up)), h = Int((box[3] - box[1] + 2 * reach).rounded(.up))
        guard w > 0, h > 0 else { return nil }
        let key: [Float] = [Float(w), Float(h), Float(em), Float(colour), box[2] - box[0], box[3] - box[1]]
        let rect = CGRect(x: CGFloat(box[0] - reach), y: CGFloat(box[1] - reach), width: CGFloat(w), height: CGFloat(h))
        if key == cachedKey, let cachedImage { return (cachedImage, rect) }
        let local: [Float] = [reach, reach, reach + box[2] - box[0], reach + box[3] - box[1]]
        let alphas = ChargePercentShade.cutoffMask(local, ChargePercentShade.cutoffRadius(Float(em)), ChargePercentShade.cutoffSigma(Float(em)),
                                                   0, 0, w, h)
        let pixels = alphas.map { UInt32(max(0, min(255, $0))) << 24 | colour }
        guard let image = argbImage(pixels, w, h) else { return nil }
        cachedKey = key
        cachedImage = image
        return (image, rect)
    }
}

// MARK: - Covered by a sheet

/// Whether something covers Home (#760 r2): a sheet at its large size, or a full-screen presentation, over the window.
/// While charging shows it looks twice a second and says when that changes; the picture and its glow rest meanwhile.
struct CoverProbe: UIViewRepresentable {
    let watching: Bool
    let changed: (Bool) -> Void

    func makeUIView(context: Context) -> CoverProbeView { CoverProbeView() }

    func updateUIView(_ view: CoverProbeView, context: Context) {
        view.changed = changed
        view.watch(watching)
    }
}

final class CoverProbeView: UIView {
    var changed: ((Bool) -> Void)?
    private var timer: Timer?
    private var wanted = false
    private var covered = false

    func watch(_ on: Bool) {
        wanted = on
        update()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        update()
    }

    private func update() {
        let should = wanted && window != nil
        if should == (timer != nil) { return }
        if should {
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            }
            check()
        } else {
            timer?.invalidate()
            timer = nil
            set(false)
        }
    }

    private func check() { set(Self.covered(window?.rootViewController)) }

    private func set(_ value: Bool) {
        if value == covered { return }
        covered = value
        changed?(value)
    }

    deinit { timer?.invalidate() }

    /// Anything presented over this root that covers it (not one on its way out).
    static func covered(_ root: UIViewController?) -> Bool {
        var next = root?.presentedViewController
        while let vc = next {
            if !vc.isBeingDismissed && covers(vc) { return true }
            next = vc.presentedViewController
        }
        return false
    }

    /// A presentation that hides Home: full screen, or a sheet at its large size; a medium sheet or a popover does not.
    static func covers(_ vc: UIViewController) -> Bool {
        switch vc.modalPresentationStyle {
        case .fullScreen, .overFullScreen, .currentContext, .overCurrentContext: return true
        case .popover, .none: return false
        default:
            guard let sheet = vc.sheetPresentationController else { return true }
            let id = sheet.selectedDetentIdentifier ?? sheet.detents.first?.identifier
            return id == nil || id == .large
        }
    }
}
