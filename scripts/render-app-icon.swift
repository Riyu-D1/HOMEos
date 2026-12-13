import Foundation
import CoreGraphics
import ImageIO

let size = 1024
let outputPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "App/Resources/Assets.xcassets/AppIcon.appiconset/HOMEosAppIcon.png"
let outputURL = URL(fileURLWithPath: outputPath)

try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
          data: nil,
          width: size,
          height: size,
          bitsPerComponent: 8,
          bytesPerRow: 0,
          space: colorSpace,
          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
      ) else {
    fatalError("Could not create the app icon graphics context")
}

func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [red, green, blue, alpha])!
}

let side = CGFloat(size)
let gradientColors = [
    rgb(0.016, 0.075, 0.125),
    rgb(0.030, 0.145, 0.205)
] as CFArray
let gradientLocations: [CGFloat] = [0, 1]
guard let gradient = CGGradient(colorsSpace: colorSpace, colors: gradientColors, locations: gradientLocations) else {
    fatalError("Could not create the app icon background gradient")
}
context.drawLinearGradient(
    gradient,
    start: CGPoint(x: 0, y: 0),
    end: CGPoint(x: side, y: side),
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
)

// An original geometric house-and-dot mark: a solid rounded house body,
// a simple roof chevron, and a bright control-point dot at its centre.
let houseColor = rgb(0.930, 0.980, 0.965)
let accentColor = rgb(0.208, 0.816, 0.729)
let shadowColor = rgb(0.0, 0.0, 0.0, 0.28)

context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -22), blur: 34, color: shadowColor)

let bodyRect = CGRect(x: 302, y: 248, width: 420, height: 322)
let bodyPath = CGPath(roundedRect: bodyRect, cornerWidth: 52, cornerHeight: 52, transform: nil)
context.addPath(bodyPath)
context.setFillColor(houseColor)
context.fillPath()

let roof = CGMutablePath()
roof.move(to: CGPoint(x: 254, y: 558))
roof.addLine(to: CGPoint(x: 512, y: 768))
roof.addLine(to: CGPoint(x: 770, y: 558))
context.addPath(roof)
context.setStrokeColor(houseColor)
context.setLineWidth(70)
context.setLineCap(.round)
context.setLineJoin(.round)
context.strokePath()

context.restoreGState()

let dotCenter = CGPoint(x: 512, y: 410)
let dotRect = CGRect(x: dotCenter.x - 57, y: dotCenter.y - 57, width: 114, height: 114)
context.addEllipse(in: dotRect)
context.setFillColor(accentColor)
context.fillPath()

guard let image = context.makeImage() else {
    fatalError("Could not render the app icon image")
}
guard let destination = CGImageDestinationCreateWithURL(outputURL as CFURL, "public.png" as CFString, 1, nil) else {
    fatalError("Could not create the PNG destination at \(outputURL.path)")
}
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else {
    fatalError("Could not write the PNG to \(outputURL.path)")
}

print("wrote \(outputURL.path)")
