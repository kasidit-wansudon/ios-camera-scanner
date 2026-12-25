import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ExportFormat: String, Sendable, CaseIterable { case pdf, jpeg, png }

extension ScannedPage {
    /// The picture as a file. It holds pixels only: no place, no camera, no date.
    public func data(as type: UTType = .jpeg, quality: Double = 0.8) throws -> Data {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { throw ScanError.writingFailed }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw ScanError.writingFailed }
        return data as Data
    }
}

/// A PDF with one page per scan. The recognised text lies invisibly over the picture, so that it can be searched,
/// selected and copied.
public func pdf(of pages: [ScannedPage], width: CGFloat = 595, quality: Double = 0.7) throws -> Data {
    let data = NSMutableData()
    guard !pages.isEmpty, let consumer = CGDataConsumer(data: data),
          let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { throw ScanError.writingFailed }
    for page in pages {
        // An image that comes from JPEG data is stored as that JPEG; any other is stored uncompressed or nearly so.
        guard let source = CGDataProvider(data: try page.data(quality: quality) as CFData),
              let picture = CGImage(jpegDataProviderSource: source, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw ScanError.writingFailed }
        var sheet = CGRect(x: 0, y: 0, width: width, height: width * CGFloat(picture.height) / CGFloat(picture.width))
        context.beginPDFPage([kCGPDFContextMediaBox: Data(bytes: &sheet, count: MemoryLayout<CGRect>.size)] as CFDictionary)
        context.draw(picture, in: sheet)
        context.setTextDrawingMode(.invisible)
        for line in page.lines { draw(line, on: sheet, in: context) }
        context.endPDFPage()
    }
    context.closePDF()
    return data as Data
}

/// Stretches the line to the width it has in the picture, so that a selection covers the printed words.
private func draw(_ line: TextLine, on sheet: CGRect, in context: CGContext) {
    let height = line.box.height * sheet.height
    let font = CTFontCreateWithName("Helvetica" as CFString, max(height * 0.8, 1), nil)
    let text = NSAttributedString(string: line.text, attributes: [.init(kCTFontAttributeName as String): font])
    let typeset = CTLineCreateWithAttributedString(text)
    let natural = CTLineGetTypographicBounds(typeset, nil, nil, nil)
    guard natural > 0 else { return }
    context.saveGState()
    context.translateBy(x: line.box.minX * sheet.width, y: (1 - line.box.maxY) * sheet.height + height * 0.2)
    context.scaleBy(x: line.box.width * sheet.width / natural, y: 1)
    context.textMatrix = .identity
    context.textPosition = .zero
    CTLineDraw(typeset, context)
    context.restoreGState()
}
