import AppKit
import CoreGraphics
import CryptoKit
import Foundation

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let sourceURL = root.appendingPathComponent("Assets.xcassets/BeixiaoguoBrand.imageset/BeixiaoguoBrand.jpg")
let outputURLs = [
    root.appendingPathComponent("Assets.xcassets/AppIcon.appiconset/AppIcon.png"),
    root.appendingPathComponent("Assets.xcassets/BeixiaoguoCrystalIcon.appiconset/BeixiaoguoCrystalIcon.png")
]
let expectedSHA256 = "6f249924ec399cf5d451d4f749c444cd9dcacf259f2fe9ec9f7a831cb79a98d0"

let data = try Data(contentsOf: sourceURL)
let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
guard digest == expectedSHA256 else {
    fatalError("Brand image checksum mismatch: \(digest)")
}
guard let source = NSImage(contentsOf: sourceURL) else {
    fatalError("Could not decode shared crystal-apple image at \(sourceURL.path); bytes=\(data.count)")
}
guard let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: 1024,
    pixelsHigh: 1024,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fatalError("Could not allocate 1024x1024 AppIcon bitmap")
}
guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
    fatalError("Could not create AppIcon graphics context")
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
context.imageInterpolation = .high
NSColor.black.setFill()
NSRect(x: 0, y: 0, width: 1024, height: 1024).fill()
source.draw(
    in: NSRect(x: 0, y: 0, width: 1024, height: 1024),
    from: NSRect(origin: .zero, size: source.size),
    operation: .copy,
    fraction: 1,
    respectFlipped: false,
    hints: [.interpolation: NSImageInterpolation.high]
)
NSGraphicsContext.restoreGraphicsState()

guard let png = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("Could not encode AppIcon PNG")
}
for outputURL in outputURLs {
    try FileManager.default.createDirectory(
        at: outputURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try png.write(to: outputURL)
    print("Generated crystal-apple app icon: \(outputURL.path)")
}
