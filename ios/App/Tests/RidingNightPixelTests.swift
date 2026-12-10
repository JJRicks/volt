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

    // MARK: UIKit-backed views under the effect (FOLLOWUPS "From #1066's finisher")

    /// The files whose views riding mode draws through night vision's colorEffect (RidingView's tree, and RidingHost's
    /// messages and Undo bar through asRidingMode). Its sheets (the editor, Range learning) are presented apart, outside it.
    static let underTheEffect = ["Riding/RidingView.swift", "Riding/RidingFrameViews.swift", "Riding/RidingGauges.swift",
                                 "Riding/RidingChips.swift", "Riding/RidingAlertBanner.swift", "Riding/RidingNumberView.swift",
                                 "Riding/RidingNightArea.swift", "Riding/RidingDiscMotion.swift", "Riding/RidingHost.swift",
                                 "LockBar.swift", "Rides/RideHomeViews.swift", "Home/VoltLineIcon.swift"]
    /// SwiftUI views drawn by a UIKit view: SwiftUI can't flatten one into a shader effect and draws its yellow placeholder
    /// instead (the riding lock's waiting ProgressView, #1066). Pure SwiftUI (Canvas, shapes, Text, VoltSpinner) draws.
    static let uikitBacked = ["ProgressView(", "Toggle(", "Slider(", "Stepper(", "Picker(", "DatePicker(", "TextField(",
                              "SecureField(", "TextEditor(", "Menu(", "Map(", "ScrollView", "List(", "Form {", "Link(",
                              "ShareLink(", "UIViewRepresentable", "UIViewControllerRepresentable", "VideoPlayer("]

    func testNothingUnderTheEffectIsDrawnByUIKit() throws {
        let views = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Sources/Views").standardized
        var found: [String] = []
        for file in Self.underTheEffect {
            let text = try String(contentsOf: views.appendingPathComponent(file), encoding: .utf8)
            for (n, line) in text.components(separatedBy: "\n").enumerated() {
                let code = line.components(separatedBy: "//").first ?? ""
                // As a name of its own: openPicker( or a .map( isn't one.
                for name in Self.uikitBacked where code.range(of: "(?<![A-Za-z0-9_.])" + NSRegularExpression.escapedPattern(for: name),
                                                             options: .regularExpression) != nil {
                    found.append("\(file):\(n + 1) \(name)")
                }
            }
        }
        XCTAssertEqual(found, [], "a UIKit-backed view inside riding mode draws as SwiftUI's yellow placeholder under night vision")
    }

    /// Why nothing under the effect may be UIKit-backed (R1b's probe, Dec 10): SwiftUI flattens the view for the effect
    /// even while it's disabled (night vision off, isEnabled false), so a ProgressView there is the yellow placeholder with
    /// night vision off and on alike. Applying the effect only while night vision shows would let one draw while it's off,
    /// but swapping the modifier in and out rebuilds the riding view (its state and VoiceOver's place) at each turn of
    /// night vision; the guard above keeps such views out instead. Written only when RENDER_DIR is set.
    func testTheEffectFlattensEvenWhileOffRender() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        func scene() -> UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }
        let end = Date().addingTimeInterval(10)
        while scene() == nil && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        func shot(amount: Float) throws {
            let box = CGRect(x: 0, y: 0, width: 120, height: 120)
            let host = UIHostingController(rootView: ZStack { Color.black; ProgressView().controlSize(.large).tint(.white) }
                .frame(width: box.width, height: box.height).nightVision(amount: amount))
            let window = UIWindow(windowScene: try XCTUnwrap(scene(), "the test host's scene"))
            window.frame = box
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }
            host.view.frame = box
            host.view.layoutIfNeeded()
            let wait = Date().addingTimeInterval(0.6)
            while Date() < wait { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(bounds: box, format: format).image { _ in window.drawHierarchy(in: box, afterScreenUpdates: true) }
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent("night-effect-progress-\(amount > 0 ? "on" : "off").png"))
        }
        try shot(amount: 0)
        try shot(amount: 1)
    }
}
