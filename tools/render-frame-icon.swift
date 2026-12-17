import AppKit
import ImageIO
import UniformTypeIdentifiers

let assets = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let vector = NSImage(contentsOf: assets.appendingPathComponent("FrameMark.imageset/FrameMark.svg"))!
let output = assets.appendingPathComponent("AppIcon.appiconset", isDirectory: true)
let side = 1024
let bounds = CGRect(x: 0, y: 0, width: side, height: side)
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let mask = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                     space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                        | CGBitmapInfo.byteOrder32Big.rawValue)!
mask.clear(bounds)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(cgContext: mask, flipped: false)
vector.draw(in: bounds)
NSGraphicsContext.restoreGraphicsState()

// Use only the vector's coverage to preserve exact brand values and avoid a color-converted SVG fill.
let rgba = mask.data!.assumingMemoryBound(to: UInt8.self)
let samples = (0..<(side * side)).map { i in UInt8(16 + (229 * Int(rgba[i * 4 + 3]) + 127) / 255) }
precondition(samples.min() == 16 && samples.max() == 245)
let rgbPixels = Data(samples.flatMap { [$0, $0, $0] })
let grayPixels = Data(samples)

for (filename, pixels, space, channels) in [
    ("AppIcon.png", rgbPixels, rgb, 3),
    ("AppIcon-Dark.png", rgbPixels, rgb, 3),
    ("AppIcon-Tinted.png", grayPixels, CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, 1)
] {
    let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: channels * 8,
                        bytesPerRow: side * channels, space: space, bitmapInfo: CGBitmapInfo(rawValue: 0),
                        provider: CGDataProvider(data: pixels as CFData)!, decode: nil,
                        shouldInterpolate: true, intent: .defaultIntent)!
    let destination = CGImageDestinationCreateWithURL(output.appendingPathComponent(filename) as CFURL,
                                                       UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    precondition(CGImageDestinationFinalize(destination))
}
