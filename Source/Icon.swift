import Foundation
import CoreGraphics
import ImageIO

// Executed only during the macOS build. Each size is rendered directly from
// the full header wordmark on the same paper color.
@main enum Icon {
    // Match the RingMod footprint. Preserve the integer inset in the 1x
    // and 2x Dock slots so the tile never loses a row to antialiasing.
    static func tile(_ pixels: Int) -> CGPath {
        let inset: CGFloat = pixels == 1024 ? 63 : 64
        let rect = CGRect(x: 0, y: 0, width: 1024, height: 1024).insetBy(dx: inset, dy: inset)
        // Pixel-sized radii keep the small corners from turning square.
        let radius: CGFloat
        switch pixels {
        case 16: radius = 5
        case 32: radius = 7.5
        case 64: radius = 14.5
        case 128: radius = 26.5
        case 256: radius = 51
        case 512: radius = 100.5
        default: radius = 203.5
        }
        let corner = radius * 1024 / CGFloat(pixels)
        return CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
    }

    static func render(_ pixels: Int) -> CGImage {
        let scale = CGFloat(pixels) / 1024
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                          bytesPerRow: 4*pixels, space: space,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: CGFloat(pixels))
        c.scaleBy(x: scale, y: -scale)

        let shape = tile(pixels)
        c.saveGState()
        if pixels >= 64 {
            c.setShadow(offset: CGSize(width: 0, height: -12*scale), blur: 24*scale,
                        color: CGColor(gray: 0, alpha: 0.26))
        }
        c.setFillColor(OOFMark.paper)
        c.addPath(shape)
        c.fillPath()
        c.restoreGState()

        // A fine edge keeps the cream tile visible against a light desktop.
        c.saveGState()
        c.addPath(shape)
        c.clip()
        c.setLineWidth(max(5, 1 / scale))
        c.setStrokeColor(CGColor(gray: 0, alpha: 0.10))
        c.addPath(shape)
        c.strokePath()
        c.restoreGState()

        let width: CGFloat = pixels <= 32 ? 820 : 780
        OOFMark.draw(in: CGRect(x: 512 - width / 2, y: 300, width: width, height: 424), context: c)
        return c.makeImage()!
    }

    // ICNS stores each PNG in a length-prefixed block. Use explicit Retina
    // slots so Finder can select the matching scale on HiDPI screens.
    private static func block(_ name: String, _ data: Data) -> Data {
        precondition(name.utf8.count == 4)
        var length = UInt32(data.count + 8).bigEndian
        var result = Data(name.utf8)
        withUnsafeBytes(of: &length) { result.append(contentsOf: $0) }
        result.append(data)
        return result
    }

    static func main() throws {
        let slots = [(16, ["icp4"]), (32, ["icp5", "ic11"]), (64, ["icp6", "ic12"]),
                     (128, ["ic07"]), (256, ["ic08", "ic13"]), (512, ["ic09", "ic14"]), (1024, ["ic10"])]
        var blocks = Data()
        for (size, names) in slots {
            let png = NSMutableData()
            let dest = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(dest, render(size), nil)
            precondition(CGImageDestinationFinalize(dest))
            for name in names { blocks.append(block(name, png as Data)) }
        }
        let file = URL(fileURLWithPath: CommandLine.arguments[1])
        try block("icns", blocks).write(to: file, options: .atomic)
    }
}
