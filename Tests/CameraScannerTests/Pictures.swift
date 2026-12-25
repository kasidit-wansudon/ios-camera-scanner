import AppKit
import CoreImage.CIFilterBuiltins
import Testing
@testable import CameraScanner

/// Draws sheets and codes and takes "photographs" of them with a pinhole camera, so that the true corners and the
/// true proportions are known to the tests.
enum Pictures {
    static let context = CIContext()

    static func draw(_ width: Int, _ height: Int, _ paint: (CGContext) -> Void) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        paint(context)
        NSGraphicsContext.current = nil
        return context.makeImage()!
    }

    /// Rows of a till receipt: the name on the left, the amount on the right.
    static let receiptRows: [(String, String)] = [
        ("Corner Market", ""), ("Receipt 1042", "24/12/2026"), ("", ""),
        ("Coffee beans 1kg", "18.50"), ("Oat milk", "2.95"), ("Rye bread", "4.20"), ("Coupon", "-1.00"), ("", ""),
        ("Subtotal", "24.65"), ("VAT 7%", "1.73"), ("TOTAL", "26.38"), ("", ""), ("Cash", "30.00"), ("Change", "3.62"),
    ]

    static func sheet(_ rows: [(String, String)], width: Int = 1000, height: Int = 1500, code: CGImage? = nil) -> CGImage {
        draw(width, height) { context in
            let style: [NSAttributedString.Key: Any] = [.font: NSFont(name: "Helvetica", size: 44)!, .foregroundColor: NSColor.black]
            for (index, row) in rows.enumerated() {
                let y = CGFloat(height - 130 - index * 72)
                (row.0 as NSString).draw(at: CGPoint(x: 90, y: y), withAttributes: style)
                let size = (row.1 as NSString).size(withAttributes: style)
                (row.1 as NSString).draw(at: CGPoint(x: CGFloat(width) - 90 - size.width, y: y), withAttributes: style)
            }
            if let code { context.draw(code, in: CGRect(x: width / 2 - 130, y: 60, width: 260, height: 260)) }
        }
    }

    /// Where the corners of a sheet of this shape appear: turned in space (degrees), then projected.
    /// `focal` is given in widths of the long side of the picture; 0.72 is the main camera of a phone.
    static func corners(ratio: Double, picture: CGSize, pitch: Double, yaw: Double, roll: Double, focal: Double = 0.72,
                        shift: CGPoint = .zero) -> Quad {
        let f = focal * max(picture.width, picture.height), radians = Double.pi / 180
        let (p, y, r) = (pitch * radians, yaw * radians, roll * radians)
        let half = CGSize(width: ratio / 2, height: 0.5), distance = focal * 1.5
        let points = [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)].map { sx, sy in
            let (x0, y0) = (sx * half.width, sy * half.height)
            let (x1, y1) = (x0 * cos(r) - y0 * sin(r), x0 * sin(r) + y0 * cos(r))
            let (x2, z2) = (x1 * cos(y), x1 * sin(y))
            let (y3, z3) = (y1 * cos(p) - z2 * sin(p), y1 * sin(p) + z2 * cos(p))
            return CGPoint(x: 0.5 + shift.x + f * x2 / (z3 + distance) / picture.width,
                           y: 0.5 + shift.y + f * y3 / (z3 + distance) / picture.height)
        }
        return Quad(corners: points)!
    }

    /// The sheet on a dark, grainy table, lit from one side.
    static func photograph(_ sheet: CGImage, at quad: Quad, size: CGSize, shadow: Bool = true) -> CGImage {
        func pixel(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height) }
        let frame = CGRect(origin: .zero, size: size)
        let warp = CIFilter.perspectiveTransform()
        warp.inputImage = CIImage(cgImage: sheet)
        (warp.topLeft, warp.topRight) = (pixel(quad.topLeft), pixel(quad.topRight))
        (warp.bottomLeft, warp.bottomRight) = (pixel(quad.bottomLeft), pixel(quad.bottomRight))

        let grain = CIFilter.randomGenerator().outputImage!.transformed(by: .init(scaleX: 40, y: 3)).applyingGaussianBlur(sigma: 3)
        let wood = CIFilter.colorMatrix()
        wood.inputImage = grain
        (wood.rVector, wood.gVector, wood.bVector) = (.init(x: 0.12), .init(x: 0.09), .init(x: 0.06))
        (wood.aVector, wood.biasVector) = (.init(x: 0), .init(x: 0.24, y: 0.15, z: 0.09, w: 1))
        var image = warp.outputImage!.composited(over: wood.outputImage!.cropped(to: frame)).applyingGaussianBlur(sigma: 0.8)
        if shadow {
            let light = CIFilter.linearGradient()
            (light.point0, light.point1) = (CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: 0))
            (light.color0, light.color1) = (.init(red: 1, green: 0.98, blue: 0.94), .init(red: 0.45, green: 0.44, blue: 0.46))
            image = image.applyingFilter("CIMultiplyCompositing", parameters: ["inputBackgroundImage": light.outputImage!])
        }
        return context.createCGImage(image.cropped(to: frame), from: frame)!
    }

    static func qr(_ text: String, side: CGFloat = 520) -> CGImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        let image = filter.outputImage!
        let scaled = image.transformed(by: .init(scaleX: side / image.extent.width, y: side / image.extent.width))
        return context.createCGImage(scaled, from: scaled.extent)!
    }

    static func ean13(_ digits: String) -> CGImage {
        let left = ["0001101", "0011001", "0010011", "0111101", "0100011", "0110001", "0101111", "0111011", "0110111", "0001011"]
        let parity = ["LLLLLL", "LLGLGG", "LLGGLG", "LLGGGL", "LGLLGG", "LGGLLG", "LGGGLL", "LGLGLG", "LGLGGL", "LGGLGL"]
        let d = digits.map { $0.wholeNumberValue! }
        func inverted(_ s: String) -> String { String(s.map { $0 == "0" ? "1" : "0" }) }
        var bars = "101"
        for (i, kind) in parity[d[0]].enumerated() { bars += kind == "L" ? left[d[i + 1]] : String(inverted(left[d[i + 1]]).reversed()) }
        bars += "01010"
        for i in 7...12 { bars += inverted(left[d[i]]) }
        bars += "101"
        return draw(600, 300) { context in
            context.setFillColor(.black)
            for (i, bar) in bars.enumerated() where bar == "1" { context.fill(CGRect(x: 60 + i * 5, y: 40, width: 5, height: 220)) }
        }
    }

    /// Brightness of a pixel, 0 to 1. Unit coordinates from the top left.
    static func brightness(_ image: CGImage, _ x: Double, _ y: Double) -> Double {
        let color = NSBitmapImageRep(cgImage: image).colorAt(x: Int(x * Double(image.width)), y: Int(y * Double(image.height)))!
        return (color.redComponent + color.greenComponent + color.blueComponent) / 3
    }
}

/// Plays prepared answers, one per frame, keyed by the time of the frame.
struct ScriptedRecognizer: Recognizer {
    var outline: @Sendable (TimeInterval) async throws -> Quad? = { _ in nil }
    var barcodes: @Sendable (TimeInterval) async throws -> [Barcode] = { _ in [] }
    var lines: @Sendable () throws -> [TextLine] = { [] }

    func outline(in frame: Frame) async throws -> Quad? { try await outline(frame.time) }
    func barcodes(in frame: Frame) async throws -> [Barcode] { try await barcodes(frame.time) }
    func text(in frame: Frame) async throws -> [TextLine] { try lines() }
}

func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Quad {
    Quad(corners: [CGPoint(x: x, y: y), CGPoint(x: x + width, y: y), CGPoint(x: x + width, y: y + height), CGPoint(x: x, y: y + height)])!
}
