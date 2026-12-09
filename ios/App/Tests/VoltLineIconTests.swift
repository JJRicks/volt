// The line icons' paths against Ui.drawSymbol's (#1016 r1 F02: the pencil). The page renders draw Canvas icons blank
// (drawHierarchy), so the glyph is drawn on its own here (ImageRenderer), and written to RENDER_DIR when it's set.

import SwiftUI
import UIKit
import XCTest
@testable import Volt

@MainActor
final class VoltLineIconTests: XCTestCase {
    /// Ui.drawSymbol's pencil: moveTo(4,16) lineTo(15.5,4.5) quadTo(17,3,18.5,4.5) lineTo(20,6) quadTo(21.5,7.5,20,9)
    /// lineTo(8,20) lineTo(3,21) close; moveTo(14,6) lineTo(19,11); moveTo(4,16) lineTo(8,20). One subpath for the body.
    func testThePencilIsAndroidsPath() {
        for key in ["pencil", "edit"] {
            var elements: [Path.Element] = []
            VoltLineIcon.paths(key).strokes.forEach { elements.append($0) }
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
            let expected: [Path.Element] = [
                .move(to: p(4, 16)), .line(to: p(15.5, 4.5)), .quadCurve(to: p(18.5, 4.5), control: p(17, 3)),
                .line(to: p(20, 6)), .quadCurve(to: p(20, 9), control: p(21.5, 7.5)), .line(to: p(8, 20)), .line(to: p(3, 21)),
                .closeSubpath,
                .move(to: p(14, 6)), .line(to: p(19, 11)),
                .move(to: p(4, 16)), .line(to: p(8, 20)),
            ]
            XCTAssertEqual(elements, expected, key)
            XCTAssertTrue(VoltLineIcon.paths(key).fills.isEmpty, key)
        }
    }

    /// The pencil drawn on its own at 10 px a unit: ink on its tip's left edge (3,21)-(4,16), none on the stray diagonal
    /// from the tip to (20,9) that a second subpath's close drew.
    func testThePencilDrawsItsTipAndNoStrayStroke() throws {
        let scale: CGFloat = 10
        let view = VoltLineIcon(key: "pencil", size: 24 * scale)
            .foregroundStyle(Color.black)
            .background(Color.white)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        if let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] {
            try XCTUnwrap(UIImage(cgImage: image).pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent("icon-pencil-240.png"))
        }
        let w = image.width, h = image.height
        XCTAssertEqual(w, 240)
        let space = CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let row = ctx.bytesPerRow
        let data = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        let bytes = Array(UnsafeBufferPointer(start: data, count: row * h))
        // Ink: a dark pixel (red channel). Rows in the buffer run top-down, the image drawn upright.
        func ink(_ x: CGFloat, _ y: CGFloat) -> Bool {
            let px = Int(x * scale), py = Int(y * scale)
            return bytes[py * row + px * 4] < 128
        }
        var total = 0
        for y in 0..<h { for x in 0..<w where bytes[y * row + x * 4] < 128 { total += 1 } }
        XCTAssertGreaterThan(total, 1000, "the glyph drew")
        XCTAssertTrue(ink(15.5 - 2.875 * 2, 4.5 + 2.875 * 2), "on the body's upper edge")
        XCTAssertTrue(ink(3.5, 18.5), "the tip's left edge, (3,21) to (4,16)")
        XCTAssertFalse(ink(11.5, 15), "no stroke from the tip (3,21) to (20,9)")
        XCTAssertFalse(ink(8.1, 17.4), "no stroke from the tip (3,21) to (20,9)")
    }
}
