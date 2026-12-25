import CoreImage
import Foundation
import ImageIO
import Testing
@testable import CameraScanner

/// Apple's Vision on real pixels.
@Suite(.serialized) struct PictureTests {
    static let size = CGSize(width: 2100, height: 2800)
    static let place = Pictures.corners(ratio: 1000.0 / 1500, picture: size, pitch: 28, yaw: -14, roll: 6)
    static let photo = Pictures.photograph(
        Pictures.sheet(Pictures.receiptRows, code: Pictures.qr("https://example.com/r/1042")), at: place, size: size)

    @Test func findsTheSheet() async throws {
        let found = try #require(try await VisionRecognizer().outline(in: Frame(Self.photo)))
        #expect(found.distance(to: Self.place) < 0.02)
        var strict = VisionRecognizer()
        strict.minimumOutlineConfidence = 1.01
        #expect(try await strict.outline(in: Frame(Self.photo)) == nil)
    }

    @Test func findsNoSheetOnAnEmptyTable() async throws {
        let table = Pictures.photograph(Pictures.sheet([]), at: rect(3, 3, 1, 1), size: Self.size)
        #expect(try await VisionRecognizer().outline(in: Frame(table)) == nil)
    }

    @Test func scansAReceiptFromAPhotograph() async throws {
        let page = try await DocumentScanner().scan(Frame(Self.photo))
        #expect(abs(Double(page.image.width) / Double(page.image.height) - 1000.0 / 1500) < 0.02)

        let receipt = Receipt(page.lines, dateOrder: .dayFirst)
        #expect(receipt.merchant == "Corner Market")
        #expect(receipt.date == DateComponents(year: 2026, month: 12, day: 24))
        #expect(receipt.items == [.init("Coffee beans 1kg", Decimal(string: "18.5")!), .init("Oat milk", Decimal(string: "2.95")!),
                                  .init("Rye bread", Decimal(string: "4.2")!), .init("Coupon", -1)])
        #expect(receipt.total == Decimal(string: "26.38"))
        #expect(receipt.addsUp == true)
    }

    /// Turned sideways a sheet loses width, tilted forward it loses height. Both come back.
    @Test(arguments: [(0.0, 45.0), (45, 0), (30, 35)]) func givesThePageItsRealProportions(pitch: Double, yaw: Double) async throws {
        let quad = Pictures.corners(ratio: 210.0 / 297, picture: Self.size, pitch: pitch, yaw: yaw, roll: 0)
        let page = try await DocumentScanner(recognizer: ScriptedRecognizer()).scan(Frame(Self.photo), outline: quad).image
        #expect(abs(Double(page.width) / Double(page.height) / (210.0 / 297) - 1) < 0.03)
    }

    /// Convex, but as seen almost from the edge. Taken literally it is a picture of several gigapixels.
    @Test func cornersSetByHandCannotFillTheMemory() async throws {
        let sliver = try #require(Quad(corners: [CGPoint(x: 0.12, y: 0.11), CGPoint(x: 0.48, y: 0.058), CGPoint(x: 0.4837, y: 0.0587), CGPoint(x: 0.99, y: 0.55)]))
        let page = try await DocumentScanner(recognizer: ScriptedRecognizer()).scan(Frame(Self.photo), outline: sliver).image
        #expect(Double(page.width * page.height) < 2.01 * Self.size.width * Self.size.height)
    }

    @Test func paperLookRemovesTheShadow() async throws {
        let quiet = ScriptedRecognizer()
        let photo = try await DocumentScanner(recognizer: quiet, look: .photo).scan(Frame(Self.photo), outline: Self.place).image
        let paper = try await DocumentScanner(recognizer: quiet, look: .paper).scan(Frame(Self.photo), outline: Self.place).image
        // Blank paper near the bright and the dark corner.
        #expect(Pictures.brightness(photo, 0.05, 0.05) - Pictures.brightness(photo, 0.95, 0.97) > 0.2)
        #expect(Pictures.brightness(paper, 0.05, 0.05) > 0.97)
        #expect(Pictures.brightness(paper, 0.95, 0.97) > 0.97)
    }

    @Test func readsTheLanguagesItIsGiven() async throws {
        let sheet = Frame(Pictures.sheet([("ข้าวผัดกุ้ง", "")], width: 600, height: 300))
        func readsThai(_ recognizer: VisionRecognizer) async throws -> Bool {
            try await recognizer.text(in: sheet).contains { $0.text.contains("ข้าว") }
        }
        #expect(try await readsThai(VisionRecognizer(languages: ["th-TH"])))
        #expect(try await !readsThai(VisionRecognizer()))
    }

    @Test func readsAQRCodeInAPhotograph() async throws {
        let code = try #require(try await VisionRecognizer().barcodes(in: Frame(Self.photo)).first)
        #expect(code.content == .link(URL(string: "https://example.com/r/1042")!, host: "example.com"))
        #expect(code.box.midX > 0.3 && code.box.midX < 0.7 && code.box.midY > 0.6)   // it is printed at the bottom
    }

    @Test func readsAnArticleNumber() async throws {
        let codes = try await VisionRecognizer().barcodes(in: Frame(Pictures.ean13("4006381333931")))
        #expect(codes.map(\.content) == [.product(gtin: "04006381333931")])
    }

    @Test func turnsAPictureTheWayItsFileSays() throws {
        let upright = Pictures.draw(300, 400) { $0.setFillColor(.black); $0.fill(CGRect(x: 0, y: 200, width: 300, height: 200)) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: file) }
        let target = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(target, upright, [kCGImagePropertyOrientation: 6] as CFDictionary)   // "turn right to show"
        #expect(CGImageDestinationFinalize(target))

        let frame = try Frame(contentsOf: file)
        #expect(frame.size == CGSize(width: 400, height: 300))
        let shown = Pictures.context.createCGImage(frame.image, from: frame.image.extent)!
        #expect(Pictures.brightness(shown, 0.9, 0.5) < 0.1)   // the dark top is now on the right
        #expect(Pictures.brightness(shown, 0.1, 0.5) > 0.9)
    }

    /// Core Image keeps the place of a cut-out, so its origin is not at zero.
    @Test func scansAPieceOfAPicture() async throws {
        let piece = CIImage(cgImage: Self.photo).cropped(to: CGRect(x: 700, y: 600, width: 1200, height: 1700))
        let page = try await DocumentScanner(recognizer: ScriptedRecognizer(), look: .photo).scan(Frame(piece), outline: rect(0.25, 0.25, 0.5, 0.5))
        let whole = CIImage(cgImage: Self.photo).cropped(to: CGRect(x: 1000, y: 1025, width: 600, height: 850))
        let expected = try #require(Pictures.context.createCGImage(whole, from: whole.extent))
        #expect(page.image.width == 600 && page.image.height == 850)
        for (x, y) in [(0.1, 0.1), (0.9, 0.1), (0.5, 0.95)] {
            #expect(abs(Pictures.brightness(page.image, x, y) - Pictures.brightness(expected, x, y)) < 0.02)
        }
    }

    @Test func aFileThatIsNoPicture() throws {
        #expect(throws: ScanError.unreadablePicture) { try Frame(contentsOf: URL(fileURLWithPath: #filePath)) }
    }

    @Test func theSampleOfTheReadme() async throws {
        let sample = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../Examples/receipt.jpg").standardized
        if ProcessInfo.processInfo.environment["DRAW_SAMPLE"] != nil {
            try ScannedPage(image: Self.photo).data(quality: 0.8).write(to: sample)
        }
        let page = try await DocumentScanner().scan(Frame(contentsOf: sample))
        #expect(Receipt(page.lines, dateOrder: .dayFirst).addsUp == true)
    }
}
