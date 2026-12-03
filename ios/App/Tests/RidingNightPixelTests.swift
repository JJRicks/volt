// Night vision's pixels: a set of colours drawn through the riding view's night-vision effect (NightVision.metal via
// View.nightVision) and read back, each compared with NightVision.filter, the Java rule's port (Android's ColorMatrix).

import SwiftUI
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class RidingNightPixelTests: XCTestCase {
    /// The eight corners of the colour cube, Volt's own riding colours and some in between.
    private let colours: [(Int, Int, Int)] = [
        (0, 0, 0), (255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 0), (255, 0, 255), (0, 255, 255), (255, 255, 255),
        (226, 35, 26), (255, 159, 10), (52, 199, 89), (128, 128, 128), (64, 32, 200), (200, 180, 20), (17, 17, 17), (240, 240, 240),
    ]
    private let side = 4

    private func render(night: Bool) throws -> [[UInt8]] {
        let side = self.side, colours = self.colours
        let view = HStack(spacing: 0) {
            ForEach(Array(colours.enumerated()), id: \.offset) { _, c in
                Rectangle().fill(Color(.sRGB, red: Double(c.0) / 255, green: Double(c.1) / 255, blue: Double(c.2) / 255))
                    .frame(width: CGFloat(side), height: CGFloat(side))
            }
        }
        .nightVision(night)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        // Read back as 8-bit sRGB, whatever the renderer's own format.
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return colours.indices.map { i in
            let x = i * side + side / 2, y = side / 2
            let o = (y * w + x) * 4
            return [data[o], data[o + 1], data[o + 2], data[o + 3]]
        }
    }

    func testEveryColourMatchesTheMatrix() throws {
        let day = try render(night: false)
        let night = try render(night: true)
        var worst = 0
        for (i, c) in colours.enumerated() {
            XCTAssertEqual(day[i].prefix(3).map(Int.init), [c.0, c.1, c.2], "night vision off leaves \(c) untouched")
            let want = NightVision.filter(c.0, c.1, c.2)
            let got = night[i].prefix(3).map(Int.init)
            for k in 0..<3 { worst = max(worst, abs(got[k] - want[k])) }
            // Half-precision colour in the shader: within one step of 255.
            XCTAssertTrue(zip(got, want).allSatisfy { abs($0 - $1) <= 1 }, "\(c): \(got) vs NightVision.filter \(want)")
            XCTAssertEqual(night[i][3], 255, "opaque stays opaque")
        }
        print("night vision pixels: \(colours.count) colours, largest difference \(worst) of 255")
    }
}
