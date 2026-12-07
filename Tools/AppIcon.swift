import CoreGraphics
import Foundation
import ImageIO

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
let burgundy = CGColor(red: 72 / 255, green: 28 / 255, blue: 41 / 255, alpha: 1)
let cream = CGColor(red: 244 / 255, green: 235 / 255, blue: 221 / 255, alpha: 1)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let image = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                              bytesPerRow: 0, space: space,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        image.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        let tile = CGRect(x: 86, y: 86, width: 852, height: 852)
        let shape = CGPath(roundedRect: tile, cornerWidth: 198, cornerHeight: 198, transform: nil)
        image.saveGState()
        image.setShadow(offset: CGSize(width: 0, height: -19), blur: 30,
                        color: CGColor(gray: 0, alpha: 0.35))
        image.setFillColor(burgundy)
        image.addPath(shape)
        image.fillPath()
        image.restoreGState()
        image.saveGState()
        image.addPath(shape)
        image.clip()
        let gradient = CGGradient(colorsSpace: space, colors: [
            CGColor(red: 0.43, green: 0.20, blue: 0.27, alpha: 1),
            burgundy,
            CGColor(red: 0.16, green: 0.055, blue: 0.088, alpha: 1)
        ] as CFArray, locations: [0, 0.52, 1])!
        image.drawLinearGradient(gradient, start: CGPoint(x: 240, y: 960),
                                 end: CGPoint(x: 830, y: 80), options: [])
        image.restoreGState()
        image.setStrokeColor(CGColor(red: 1, green: 0.88, blue: 0.81, alpha: 0.24))
        image.setLineWidth(4)
        image.addPath(shape)
        image.strokePath()

        image.setFillColor(cream)
        for (y, width) in [(723, 150), (656, 104)] {
            let stripe = CGRect(x: 229, y: y, width: width, height: 33)
            image.addPath(CGPath(roundedRect: stripe, cornerWidth: 16.5, cornerHeight: 16.5, transform: nil))
            image.fillPath()
        }
        image.setStrokeColor(cream)
        image.setLineWidth(53)
        image.setLineCap(.round)
        image.setLineJoin(.round)
        func stroke(_ points: [CGPoint]) {
            image.addLines(between: points)
            image.strokePath()
        }
        stroke([CGPoint(x: 305, y: 553), CGPoint(x: 716, y: 553)])
        stroke([CGPoint(x: 638, y: 631), CGPoint(x: 716, y: 553), CGPoint(x: 638, y: 475)])
        stroke([CGPoint(x: 719, y: 392), CGPoint(x: 308, y: 392)])
        stroke([CGPoint(x: 386, y: 470), CGPoint(x: 308, y: 392), CGPoint(x: 386, y: 314)])

        let suffix = scale == 1 ? "" : "@2x"
        let url = directory.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination))
    }
}
