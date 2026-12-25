import CoreImage
import CoreImage.CIFilterBuiltins

/// A sheet of paper, cut out, straightened and read.
public struct ScannedPage: @unchecked Sendable {   // CGImage is immutable
    public let image: CGImage
    public let lines: [TextLine]
    /// Where the sheet was in the picture. Nil when none was found; then the page is the whole picture.
    public let outline: Quad?

    public init(image: CGImage, lines: [TextLine] = [], outline: Quad? = nil) {
        (self.image, self.lines, self.outline) = (image, lines, outline)
    }

    /// The text from top to bottom, one printed row per line.
    public var text: String { TextRow.rows(of: lines).map(\.text).joined(separator: "\n") }
}

public struct DocumentScanner: Sendable {
    public enum Look: Sendable {
        case photo
        /// Evens out shadows and turns the paper white. For print; it washes out photographs.
        case paper
    }

    public var look: Look
    private let recognizer: any Recognizer

    public init(recognizer: any Recognizer = VisionRecognizer(), look: Look = .paper) {
        (self.recognizer, self.look) = (recognizer, look)
    }

    public func scan(_ frame: Frame) async throws -> ScannedPage {
        try await scan(frame, outline: recognizer.outline(in: frame))
    }

    /// Scans with an outline that is known already, for example one the user has corrected by hand.
    public func scan(_ frame: Frame, outline: Quad?) async throws -> ScannedPage {
        var image = frame.image
        if let outline { image = straighten(image, outline) }
        if look == .paper { image = whiten(image) }
        guard let page = Self.context.createCGImage(image, from: image.extent.integral) else { throw ScanError.renderingFailed }
        return ScannedPage(image: page, lines: try await recognizer.text(in: Frame(page)), outline: outline)
    }

    private func straighten(_ image: CIImage, _ quad: Quad) -> CIImage {
        let size = image.extent.size
        func pixel(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height) }
        func length(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(pixel(a).x - pixel(b).x, pixel(a).y - pixel(b).y) }

        let filter = CIFilter.perspectiveCorrection()
        filter.inputImage = image
        (filter.topLeft, filter.topRight) = (pixel(quad.topLeft), pixel(quad.topRight))
        (filter.bottomLeft, filter.bottomRight) = (pixel(quad.bottomLeft), pixel(quad.bottomRight))
        let flat = filter.outputImage!

        // The filter takes the proportions from the edges in the picture. Stretch to the real ones.
        let ratio = quad.aspectRatio(in: size)
        let width = max(length(quad.topLeft, quad.topRight), length(quad.bottomLeft, quad.bottomRight))
        let height = max(length(quad.topLeft, quad.bottomLeft), length(quad.topRight, quad.bottomRight))
        var target = CGSize(width: max(width, height * ratio), height: max(height, width / ratio))
        // Corners set by hand can describe a sheet seen almost from its edge, which would become gigapixels.
        let shrink = min(1, (2 * size.width * size.height / (target.width * target.height)).squareRoot())
        target = CGSize(width: max(1, (target.width * shrink).rounded()), height: max(1, (target.height * shrink).rounded()))
        return Frame(flat).image
            .transformed(by: .init(scaleX: target.width / flat.extent.width, y: target.height / flat.extent.height),
                         highQualityDownsample: true)
            .cropped(to: CGRect(origin: .zero, size: target))
    }

    /// Divides the page by its own background: the brightest value nearby, which is the paper between the letters.
    private func whiten(_ image: CIImage) -> CIImage {
        let radius = Float(max(image.extent.width, image.extent.height) / 60)
        let brightest = CIFilter.morphologyMaximum()
        (brightest.inputImage, brightest.radius) = (image.clampedToExtent(), radius)
        let blur = CIFilter.gaussianBlur()
        (blur.inputImage, blur.radius) = (brightest.outputImage, radius)
        let divide = CIFilter.divideBlendMode()
        (divide.inputImage, divide.backgroundImage) = (blur.outputImage, image)
        return divide.outputImage!.cropped(to: image.extent)
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])
}

/// Text that stands on one printed row, for example a dish on the left and its price on the right.
struct TextRow {
    var lines: [TextLine]
    var text: String { lines.map(\.text).joined(separator: " ") }

    static func rows(of lines: [TextLine]) -> [TextRow] {
        var rows: [TextRow] = []
        for line in lines.sorted(by: { $0.box.midY < $1.box.midY }) {
            // Same row: the middles are closer than half the height of the smaller one.
            if let last = rows.last?.lines.last, abs(last.box.midY - line.box.midY) < min(last.box.height, line.box.height) / 2 {
                rows[rows.count - 1].lines.append(line)
            } else {
                rows.append(TextRow(lines: [line]))
            }
        }
        return rows.map { TextRow(lines: $0.lines.sorted { $0.box.minX < $1.box.minX }) }
    }
}
