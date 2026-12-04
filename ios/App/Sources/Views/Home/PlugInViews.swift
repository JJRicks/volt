// Clean Home's "Plug in" (Android's ChargeTransition.Clean) on the iPhone: VoltKit's ChargeTransition gives each part's
// share of the change at a moment; this places them. The parked photo's copy glides and scales into the charging
// picture's place (drawn over the top area), the picture's layers grow out of the photo's box, and the percentage
// travels from the card's place and size to its own. Where there is nothing to travel between (no photo in the card, no
// picture or photo in the stage, no number) the two numbers crossfade instead. Every place is in the top area's own
// coordinate space (PlugIn.space), measured from the two moments' resting layouts: nothing measured is ever moved.

import SwiftUI
import UIKit
import VoltKit

enum PlugIn {
    /// The top area's coordinate space, which both moments report their places in.
    static let space = "plug-in"
    /// The Charging pill's and the readings' rise below their places (ChargeTransition.apply's 10 and 14 dp).
    static let lineRise: CGFloat = 10, rowsRise: CGFloat = 14

    /// The charging view's places, at rest: the stage in the top area, the picture's (or the stage photo's) drawn box in
    /// the stage, and the percentage's top-left in the stage with its text size.
    struct Hero: Equatable {
        var stage: CGRect = .zero
        var image: CGRect?
        var percent: CGPoint?
        var percentSize: CGFloat = 0
    }

    /// The battery card's places in the top area: its photo's drawn box and its percentage's digits.
    struct Parked: Equatable {
        var photo: CGRect?
        var digits: CGRect?
    }

    /// The flight's geometry at one moment: the parked photo's copy, and the charging view's transforms.
    struct Frame: Equatable {
        var look = Look()
        /// The parked photo's copy: where it draws in the top area and its opacity; nil: none (nothing to travel between).
        var flight: CGRect?
        var flightAlpha: Double = 0
        /// The card's own photo and number: hidden while their copies travel.
        var parkedPhoto = true
        var parkedNumber: Double = 1
    }

    /// The charging view's parts at one moment of the change (ChargeTransition.Hero's hooks).
    struct Look: Equatable {
        var images: Double = 1
        /// The picture's (or photo's) scale round the stage's top-left, then its shift (points).
        var imageScale: CGFloat = 1
        var imageShift: CGSize = .zero
        var glow: Double = 1
        var line: Double = 1
        var rows: Double = 1
        var percent: Double = 1
        /// The percentage's scale round its top-left, then its shift.
        var percentScale: CGFloat = 1
        var percentShift: CGSize = .zero
        /// The number's shade (ChargePercentShadeView) follows its flight's baseline, unscaled (Android's Shade.draw).
        var shadeShift: CGSize = .zero
        var arrival = ChargeArrival.rest
        var holdPulse = false

        static let rest = Look()
        var lineOffset: CGFloat { (1 - line) * PlugIn.lineRise }
        var rowsOffset: CGFloat { (1 - rows) * PlugIn.rowsRise }
    }

    /// A text's line height per point of its size in Saira Bold (both numbers' font): a digits' box height gives its size.
    static let lineShare: CGFloat = {
        guard let font = UIFont(name: Saira.Weight.bold.rawValue, size: 100) else { return 1.2 }
        return font.lineHeight / 100
    }()

    /// The baseline below a line's top per point of size in Saira Bold.
    static let ascenderShare: CGFloat = {
        guard let font = UIFont(name: Saira.Weight.bold.rawValue, size: 100) else { return 1 }
        return font.ascender / 100
    }()

    /// Where everything is at `parts` (ChargeTransition.Clean.apply), from the two moments' resting places. A side with
    /// no reading (the dash) reports no number, so the numbers crossfade.
    static func frame(_ parts: ChargeTransition.CleanParts, hero: Hero?, parked: Parked, lineShare: CGFloat = PlugIn.lineShare,
                      ascenderShare: CGFloat = PlugIn.ascenderShare) -> Frame {
        var out = Frame()
        var look = Look()
        look.images = parts.images
        look.glow = parts.glow
        look.line = parts.line
        look.rows = parts.rows
        look.arrival = ChargeArrival(plug: parts.plug, charge: parts.charge, fill: parts.fill)
        look.holdPulse = parts.holdPulse
        guard let hero, let image = hero.image, !image.isEmpty, let from = parked.photo, !from.isEmpty, let percent = hero.percent,
              let digits = parked.digits, digits.height > 0, hero.percentSize > 0 else {
            // Nothing to travel between: the two numbers crossfade on the card's own fade, so one is always readable.
            look.percent = parts.numbers
            out.look = look
            return out
        }
        // The photo and the picture share a centre and a height on the way, crossfading.
        let to = image.offsetBy(dx: hero.stage.minX, dy: hero.stage.minY)
        let f = CGFloat(parts.glide)
        let cx = lerp(from.midX, to.midX, f), cy = lerp(from.midY, to.midY, f)
        let h = lerp(from.height, to.height, f)
        let w = h * from.width / max(1, from.height)
        out.flight = CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
        out.flightAlpha = parts.photo
        out.parkedPhoto = false
        out.parkedNumber = 0
        let k = h / max(1, to.height)
        look.imageScale = k
        look.imageShift = CGSize(width: cx - hero.stage.minX - k * image.midX, height: cy - hero.stage.minY - k * image.midY)
        // The percentage travels from the card's to its own place, its size between the two.
        let q = CGFloat(parts.number)
        let rest = CGPoint(x: hero.stage.minX + percent.x, y: hero.stage.minY + percent.y)
        let x = lerp(digits.minX, rest.x, q), y = lerp(digits.minY, rest.y, q)
        let size = lerp(digits.height / max(0.01, lineShare), hero.percentSize, q)
        look.percentScale = size / hero.percentSize
        look.percentShift = CGSize(width: x - rest.x, height: y - rest.y)
        // Its baseline's shift (the flight scales round the top-left, Android's round the baseline's left end).
        look.shadeShift = CGSize(width: x - rest.x, height: y - rest.y + ascenderShare * (size - hero.percentSize))
        look.percent = 1
        out.look = look
        return out
    }

    /// The drawn box of an image `size` fitted into `box` (scaledToFit, centred).
    static func fitted(_ size: CGSize, in box: CGRect) -> CGRect? {
        guard size.width > 0, size.height > 0, box.width > 0, box.height > 0 else { return nil }
        let s = min(box.width / size.width, box.height / size.height)
        let w = size.width * s, h = size.height * s
        return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
    }

    private static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
}

/// The picture's plug-in as charging arrives (ChargePicture.arrival): the cable past the cut-out drawn in from the screen's
/// edge (1: all of it), a bright dash running in along it (nil: none), the bay's cells lit to a share (0: none).
struct ChargeArrival: Equatable {
    var plug: Double = 1
    var charge: Double?
    var fill: Double = 0
    static let rest = ChargeArrival()
}

/// The parked photo's copy on its way, over the top area (never clipped by the card it leaves).
struct PlugInFlight: View {
    let image: UIImage
    let rect: CGRect
    let alpha: Double

    var body: some View {
        Image(uiImage: image).resizable().interpolation(.high)
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .opacity(alpha)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    /// A charging-view part's flight: scaled round its own top-left, then shifted (render only: its layout stays put).
    func plugInMove(scale: CGFloat, shift: CGSize) -> some View {
        scaleEffect(scale, anchor: .topLeading).offset(shift)
    }
}
