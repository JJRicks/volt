// A page drawn to a PNG for the render tests that run only when RENDER_DIR is set (remote-test.sh --renders): first
// used by #998's and #991's port (Back up after a saved file that didn't read back; Security with the PIN switch's change
// waiting for its read). 320 and 375 pt, default and largest text, dark as Android's renders (light where asked).
import SwiftUI
import UIKit
import XCTest

enum TestRenderPNG {
    @MainActor
    /// `prepare` runs once the page is on screen and settled (a page drawn before this one has gone by then), and again
    /// after the page settles once more, right before it is drawn (so it must do nothing the second time unless needed).
    static func png<V: View>(_ view: V, width: CGFloat, type: DynamicTypeSize, to url: URL, scheme: ColorScheme = .dark,
                             prepare: (() -> Void)? = nil) throws {
        try XCTUnwrap(image(view, width: width, type: type, scheme: scheme, prepare: prepare).pngData()).write(to: url)
    }

    /// #1042's light renders name the look as UIKit's style; the same drawing as `scheme:` above.
    @MainActor
    static func png<V: View>(_ view: V, width: CGFloat, type: DynamicTypeSize, to url: URL, style: UIUserInterfaceStyle,
                             prepare: (() -> Void)? = nil) throws {
        try png(view, width: width, type: type, to: url, scheme: style == .light ? .light : .dark, prepare: prepare)
    }

    /// The same drawing as an image (2x), for tests that read its pixels as well (`height` taller to see more).
    @MainActor
    static func image<V: View>(_ view: V, width: CGFloat, type: DynamicTypeSize, scheme: ColorScheme = .dark,
                               height: CGFloat = 667, prepare: (() -> Void)? = nil) -> UIImage {
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        let style: UIUserInterfaceStyle = scheme == .dark ? .dark : .light
        let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, type))
        host.overrideUserInterfaceStyle = style
        host.traitOverrides.preferredContentSizeCategory = type == .large ? .large : .accessibilityExtraExtraExtraLarge
        let window = UIWindow(frame: frame)
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(0.4)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        if let prepare {
            prepare()
            let again = Date().addingTimeInterval(0.3)
            while Date() < again { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            prepare()
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        window.rootViewController = nil
        return image
    }
    static var sizes: [(String, CGFloat, DynamicTypeSize)] {
        [("320-default", 320, .large), ("375-default", 375, .large), ("320-largest", 320, .accessibility5), ("375-largest", 375, .accessibility5)]
    }
}
