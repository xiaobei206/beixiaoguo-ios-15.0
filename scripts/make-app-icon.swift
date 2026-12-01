import AppKit
import CoreGraphics
import Foundation

let size = 1024
guard let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
    fatalError("Could not create AppIcon bitmap")
}
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
let cg = context.cgContext
cg.setAllowsAntialiasing(true)
cg.setShouldAntialias(true)

let bounds = CGRect(x: 0, y: 0, width: size, height: size)
let colors = [
    NSColor(calibratedRed: 0.035, green: 0.30, blue: 0.20, alpha: 1).cgColor,
    NSColor(calibratedRed: 0.12, green: 0.62, blue: 0.36, alpha: 1).cgColor
] as CFArray
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
cg.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: size, y: size), options: [])

cg.setFillColor(NSColor(calibratedWhite: 1, alpha: 0.07).cgColor)
cg.fillEllipse(in: CGRect(x: 90, y: 660, width: 350, height: 350))
cg.fillEllipse(in: CGRect(x: 680, y: 40, width: 300, height: 300))

// The orange fruit.
let fruitRect = CGRect(x: 250, y: 190, width: 540, height: 570)
cg.saveGState()
cg.addEllipse(in: fruitRect)
cg.clip()
let fruitColors = [
    NSColor(calibratedRed: 1.0, green: 0.70, blue: 0.18, alpha: 1).cgColor,
    NSColor(calibratedRed: 0.98, green: 0.30, blue: 0.10, alpha: 1).cgColor
] as CFArray
let fruitGradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: fruitColors, locations: [0, 1])!
cg.drawLinearGradient(fruitGradient, start: CGPoint(x: 270, y: 740), end: CGPoint(x: 760, y: 180), options: [])
cg.restoreGState()

// Soft fruit highlight.
cg.setFillColor(NSColor(calibratedWhite: 1, alpha: 0.28).cgColor)
cg.addEllipse(in: CGRect(x: 355, y: 555, width: 95, height: 135))
cg.fillPath()

// Stem.
cg.setStrokeColor(NSColor(calibratedRed: 0.24, green: 0.15, blue: 0.08, alpha: 1).cgColor)
cg.setLineWidth(28)
cg.setLineCap(.round)
cg.move(to: CGPoint(x: 515, y: 725))
cg.addCurve(to: CGPoint(x: 548, y: 835), control1: CGPoint(x: 505, y: 775), control2: CGPoint(x: 530, y: 817))
cg.strokePath()

// Leaf.
let leaf = CGMutablePath()
leaf.move(to: CGPoint(x: 525, y: 820))
leaf.addCurve(to: CGPoint(x: 745, y: 885), control1: CGPoint(x: 600, y: 950), control2: CGPoint(x: 730, y: 955))
leaf.addCurve(to: CGPoint(x: 525, y: 820), control1: CGPoint(x: 700, y: 790), control2: CGPoint(x: 585, y: 790))
cg.addPath(leaf)
cg.setFillColor(NSColor(calibratedRed: 0.70, green: 0.91, blue: 0.47, alpha: 1).cgColor)
cg.fillPath()
cg.setStrokeColor(NSColor(calibratedRed: 0.28, green: 0.55, blue: 0.20, alpha: 1).cgColor)
cg.setLineWidth(9)
cg.move(to: CGPoint(x: 540, y: 828))
cg.addQuadCurve(to: CGPoint(x: 705, y: 882), control: CGPoint(x: 615, y: 900))
cg.strokePath()

NSGraphicsContext.restoreGraphicsState()
let out = URL(fileURLWithPath: "Assets.xcassets/AppIcon.appiconset/AppIcon.png")
try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
guard let png = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("Could not encode AppIcon PNG")
}
try png.write(to: out)
print("Generated \(out.path)")
