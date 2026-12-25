import CoreImage
import Foundation
import ImageIO
import Vision

/// A picture to look at, already upright, and the moment it was taken.
public struct Frame: @unchecked Sendable {   // CIImage is immutable
    public let image: CIImage
    public let time: TimeInterval

    public init(_ image: CIImage, time: TimeInterval = 0) {
        self.image = image.transformed(by: .init(translationX: -image.extent.minX, y: -image.extent.minY))
        self.time = time
    }

    public init(_ image: CGImage, time: TimeInterval = 0) { self.init(CIImage(cgImage: image), time: time) }

    /// Reads a file and turns it the way its EXIF orientation says.
    public init(contentsOf url: URL) throws {
        guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
            throw ScanError.unreadablePicture
        }
        self.init(image)
    }

    public var size: CGSize { image.extent.size }
}

public struct TextLine: Sendable, Equatable, Codable {
    public var text: String
    /// Where the line is, 0 to 1 from the top left.
    public var box: CGRect
    public var confidence: Float

    public init(_ text: String, box: CGRect, confidence: Float = 1) {
        (self.text, self.box, self.confidence) = (text, box, confidence)
    }
}

public enum ScanError: Error, Equatable {
    case unreadablePicture, renderingFailed, cameraNotAllowed, cameraUnavailable, writingFailed
    case database(String)
}

/// What the scanner needs to know about a picture. `VisionRecognizer` is the real one; tests and previews use their own.
public protocol Recognizer: Sendable {
    func outline(in frame: Frame) async throws -> Quad?
    func barcodes(in frame: Frame) async throws -> [Barcode]
    func text(in frame: Frame) async throws -> [TextLine]
}

/// Recognition on the device with Apple's Vision framework.
public struct VisionRecognizer: Recognizer {
    public var languages: [String]
    public var symbologies: [VNBarcodeSymbology]
    /// Outlines Vision is less sure about are ignored.
    public var minimumOutlineConfidence: Float = 0.6

    public init(languages: [String] = ["en-US"],
                symbologies: [VNBarcodeSymbology] = [.qr, .aztec, .dataMatrix, .pdf417, .ean13, .ean8, .upce, .code128, .code39, .itf14]) {
        (self.languages, self.symbologies) = (languages, symbologies)
    }

    public func outline(in frame: Frame) async throws -> Quad? {
        let found = try await perform(frame) { VNDetectDocumentSegmentationRequest() } read: { (request: VNDetectDocumentSegmentationRequest) in
            (request.results ?? []).map { ($0.confidence, [$0.topLeft, $0.topRight, $0.bottomRight, $0.bottomLeft]) }
        }
        guard let (confidence, corners) = found.first, confidence >= minimumOutlineConfidence else { return nil }
        return Quad(corners: corners.map { CGPoint(x: $0.x, y: 1 - $0.y) })
    }

    public func barcodes(in frame: Frame) async throws -> [Barcode] {
        try await perform(frame) {
            let request = VNDetectBarcodesRequest()
            request.symbologies = symbologies
            return request
        } read: { (request: VNDetectBarcodesRequest) in
            (request.results ?? []).compactMap { code in
                code.payloadStringValue.map { Barcode($0, symbology: code.symbology, box: code.boundingBox.flipped) }
            }
        }
    }

    public func text(in frame: Frame) async throws -> [TextLine] {
        try await perform(frame) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = languages
            request.usesLanguageCorrection = false   // it "corrects" prices and article numbers
            return request
        } read: { (request: VNRecognizeTextRequest) in
            (request.results ?? []).compactMap { line in
                line.topCandidates(1).first.map { TextLine($0.string, box: line.boundingBox.flipped, confidence: $0.confidence) }
            }
        }
    }

    /// Vision blocks its thread, so it gets one of its own instead of one from Swift's small pool.
    private func perform<R: VNRequest, T: Sendable>(
        _ frame: Frame, make: () -> R, read: @escaping @Sendable (R) -> T
    ) async throws -> T {
        let job = Job(request: make())
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                Self.queue.async {
                    continuation.resume(with: Result {
                        try VNImageRequestHandler(ciImage: frame.image).perform([job.request])
                        return read(job.request)
                    })
                }
            }
        } onCancel: { job.request.cancel() }   // the one call Vision allows from another thread
    }

    private struct Job<R: VNRequest>: @unchecked Sendable { let request: R }
    private static let queue = DispatchQueue(label: "CameraScanner.vision", qos: .userInitiated, attributes: .concurrent)
}

private extension CGRect {
    var flipped: CGRect { CGRect(x: minX, y: 1 - maxY, width: width, height: height) }
}
