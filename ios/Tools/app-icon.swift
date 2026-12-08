// The iPhone's app icon from Android's launcher icon: res/drawable/ic_volt_foreground.xml (the Volt bolt) drawn on
// res/values/launcher_colors.xml's volt_launcher_background, as one square, opaque 1024 px PNG for the asset catalog
// (ios/App/Resources/Assets.xcassets/AppIcon.appiconset). The framing is the website's icon (site/src/favicon.svg,
// viewBox 14 14 80 80 of the 108 dp canvas); iOS rounds the corners itself.
// usage, from the repository root: swift ios/Tools/app-icon.swift [out.png]
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1]
    : "ios/App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
let px = 1024, origin = 14.0, side = 80.0

func read(_ path: String) -> String {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { fatalError("app-icon: run from the repository root (\(path))") }
    return text
}
func hex(_ s: Substring) -> UInt32 { UInt32(s.dropFirst(), radix: 16)! }

let colors = read("res/values/launcher_colors.xml")
guard let entry = colors.range(of: #"name="volt_launcher_background">#[0-9A-Fa-f]{6}<"#, options: .regularExpression) else {
    fatalError("app-icon: no volt_launcher_background in launcher_colors.xml")
}
let background = hex(colors[entry].split(separator: ">")[1].dropLast())
// Each <path>: its fill and its outline ("M x,y L x,y ... Z", straight lines only), in drawing order.
let vector = read("res/drawable/ic_volt_foreground.xml")
var paths: [(UInt32, [CGPoint])] = []
for chunk in vector.components(separatedBy: "<path").dropFirst() {
    func attr(_ name: String) -> String { chunk.components(separatedBy: name + "=\"")[1].components(separatedBy: "\"")[0] }
    let data = attr("android:pathData")
    precondition(data.allSatisfy { "ML Z,.0123456789".contains($0) }, "app-icon: only M, L and Z are drawn")
    let points = data.split(whereSeparator: { "MLZ ".contains($0) }).map { pair -> CGPoint in
        let xy = pair.split(separator: ",").map { Double($0)! }
        return CGPoint(x: xy[0], y: xy[1])
    }
    paths.append((hex(Substring(attr("android:fillColor"))), points))
}
precondition(!paths.isEmpty, "app-icon: no paths in ic_volt_foreground.xml")

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func color(_ rgb: UInt32) -> CGColor {
    let r = CGFloat((rgb >> 16) & 255) / 255, g = CGFloat((rgb >> 8) & 255) / 255, b = CGFloat(rgb & 255) / 255
    return CGColor(colorSpace: space, components: [r, g, b, 1])!
}
ctx.setFillColor(color(background))
ctx.fill(CGRect(x: 0, y: 0, width: px, height: px))
let scale = Double(px) / side
// Android's y grows downward, CoreGraphics' upward.
func place(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - origin) * scale, y: Double(px) - (p.y - origin) * scale) }
for (fill, points) in paths {
    ctx.beginPath()
    ctx.move(to: place(points[0]))
    for p in points.dropFirst() { ctx.addLine(to: place(p)) }
    ctx.closePath()
    ctx.setFillColor(color(fill))
    ctx.fillPath()
}
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
precondition(CGImageDestinationFinalize(dest), "app-icon: could not write \(out)")
print("app-icon: wrote \(out)")
