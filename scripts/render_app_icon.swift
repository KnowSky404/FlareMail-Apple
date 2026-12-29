import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Exact geometry of the owner-approved FlareMail Web favicon. The default
// icon has an opaque warm-white tile; the dark icon has a transparent
// background so iOS provides its own material. Source: docs/RELEASE.md.
let size = 1024
let dark = CommandLine.arguments.dropFirst(2).contains("--dark")
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                        bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: (dark ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
if dark {
    context.clear(CGRect(x: 0, y: 0, width: size, height: size))
} else {
    context.setFillColor(red: 255.0 / 255, green: 249.0 / 255, blue: 242.0 / 255, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: size, height: size))
}
context.translateBy(x: 128, y: 896)
context.scaleBy(x: 12, y: -12)
let flame: (Double, Double, Double) = dark ? (255, 154, 69) : (205, 78, 15)
context.setFillColor(red: flame.0 / 255, green: flame.1 / 255, blue: flame.2 / 255, alpha: 1)
let shape = CGMutablePath()
func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
func line(_ x: Double, _ y: Double) { shape.addLine(to: p(x, y)) }
func curve(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ x: Double, _ y: Double) {
    shape.addCurve(to: p(x, y), control1: p(x1, y1), control2: p(x2, y2))
}
shape.move(to: p(8, 36)); line(32, 52); line(56, 36); line(56, 50)
curve(56, 55.5, 51.5, 60, 46, 60); line(18, 60)
curve(12.5, 60, 8, 55.5, 8, 50); line(8, 36); shape.closeSubpath()
shape.move(to: p(33, 4))
curve(35, 12, 31, 18, 23, 24); curve(15, 30, 12, 36, 17, 42); line(28, 49)
curve(26, 42, 28, 37, 34, 32); curve(43, 25, 45, 14, 33, 4); shape.closeSubpath()
shape.move(to: p(40, 19))
curve(45, 25, 47, 32, 44, 38); curve(42, 43, 37, 47, 32, 50)
curve(31, 44, 33, 39, 38, 35); curve(43, 30, 43, 25, 40, 19); shape.closeSubpath()
context.addPath(shape)
context.fillPath()

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let png = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(png, context.makeImage()!, nil)
precondition(CGImageDestinationFinalize(png))
