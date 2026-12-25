import Foundation
import ImageIO
import PDFKit
import SQLite3
import Testing
@testable import CameraScanner

private func page(_ lines: [TextLine] = [TextLine("Crème brûlée 100%", box: CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.04), confidence: 0.5),
                                         TextLine("ชาเย็น", box: CGRect(x: 0.1, y: 0.8, width: 0.2, height: 0.04))]) -> ScannedPage {
    ScannedPage(image: Pictures.sheet(Pictures.receiptRows, width: 600, height: 900), lines: lines)
}

@Suite struct ExportTests {
    @Test func theTextOfThePDFLiesOverThePicture() throws {
        let document = try #require(PDFDocument(data: try pdf(of: [page(), page([])])))
        #expect(document.pageCount == 2)
        let first = try #require(document.page(at: 0))
        #expect(first.bounds(for: .mediaBox).size == CGSize(width: 595, height: 892.5))
        #expect(document.page(at: 1)?.string?.contains(where: \.isLetter) != true)

        let found = try #require(document.findString("brûlée 100%").first)
        let word = found.bounds(for: first)
        #expect(abs(word.maxX - 0.6 * 595) < 6)                       // ends where the line ends
        #expect(abs(word.midY - (1 - 0.22) * 892.5) < 12)
        #expect(document.findString("ชาเย็น").count == 1)
    }

    @Test func theTextCannotBeSeen() throws {
        let blank = ScannedPage(image: Pictures.draw(300, 400) { _ in }, lines: [TextLine("IIIIIIII", box: CGRect(x: 0, y: 0.3, width: 1, height: 0.4))])
        let document = try #require(PDFDocument(data: try pdf(of: [blank])))   // a page needs its document to draw
        let image = try #require(document.page(at: 0)?.thumbnail(of: CGSize(width: 300, height: 400), for: .mediaBox)
            .cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect((1..<50).allSatisfy { Pictures.brightness(image, Double($0) / 50, 0.5) > 0.98 })
    }

    @Test func aPDFOfNothingIsAnError() {
        #expect(throws: ScanError.writingFailed) { try pdf(of: []) }
    }

    @Test func aPictureTellsNothingAboutItsOrigin() throws {
        let source = try #require(CGImageSourceCreateWithData(try page().data() as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyGPSDictionary] == nil && properties[kCGImagePropertyTIFFDictionary] == nil)
        #expect(try page().data(quality: 0.2).count < page().data(quality: 0.9).count)
    }
}

@Suite struct HistoryTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("scans-\(UUID())")
    func files() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix("scans.sqlite") })
    }

    @Test func keepsScansAcrossStartsAndMoves() async throws {
        let moved = folder.appendingPathExtension("moved")
        defer { try? FileManager.default.removeItem(at: moved) }
        var history: ScanHistory? = try ScanHistory(folder: folder)
        let id = try await history!.add(page(), at: Date(timeIntervalSince1970: 100))
        try await history!.add(Barcode("https://example.com", symbology: .qr), at: Date(timeIntervalSince1970: 200))
        history = nil
        try FileManager.default.moveItem(at: folder, to: moved)   // what an app update does on iOS

        let again = try ScanHistory(folder: moved)
        let entries = try await again.entries()
        #expect(entries.map(\.kind) == [.qr, .document])
        #expect(entries[1].id == id && entries[1].confidence == 0.75 && entries[1].scannedAt.timeIntervalSince1970 == 100)
        #expect(FileManager.default.fileExists(atPath: try #require(entries[1].picture).path))
        #expect(try await again.page(id)?.lines == page().lines)
        #expect(try await again.page(entries[0].id) == nil)
    }

    @Test func searchTakesTheTextLiterally() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let history = try ScanHistory(folder: folder)
        for text in ["100% wool", "1000 wool", "a_b", "acb", #"c:\x"#, "'; DROP TABLE scans; --"] {
            try await history.add(Barcode(text, symbology: .code128))
        }
        func found(_ text: String) async throws -> [String] { try await history.entries(matching: text).map(\.content) }
        #expect(try await found("100%") == ["100% wool"])
        #expect(try await found("a_b") == ["a_b"])
        #expect(try await found(#"\x"#) == [#"c:\x"#])
        #expect(try await found("'; DROP TABLE scans; --").count == 1)
        #expect(try await found("WOOL").count == 2)
        #expect(try await history.entries(.qr).isEmpty)
        #expect(try await history.entries(limit: 2).count == 2)
        #expect(try await history.entries(limit: -1).isEmpty)
    }

    @Test func deletingAScanLeavesNothingBehind() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let history = try ScanHistory(folder: folder)
        let kept = try await history.add(page()), gone = try await history.add(page())
        let export = try #require(try await history.export(gone, as: .pdf))
        #expect(PDFDocument(url: export)?.string?.contains("brûlée") == true)
        #expect(try await history.export(gone, as: .png) != nil)
        #expect(try files().count == 4)

        try await history.delete(gone)
        #expect(try await history.entries().map(\.id) == [kept])
        #expect(try files().count == 1)
        var db: OpaquePointer?
        sqlite3_open(folder.appendingPathComponent("scans.sqlite").path, &db)
        defer { sqlite3_close(db) }
        #expect(sqlite3_exec(db, "SELECT 1 / (SELECT count(*) = 0 FROM scan_exports)", { _, _, value, _ in value?[0] == nil ? 1 : 0 }, nil, nil) == SQLITE_OK)
        #expect(try await history.export(gone, as: .pdf) == nil)
        #expect(try await history.export(kept, as: .jpeg) != nil)
    }

    @Test func removesFilesOfAnInterruptedScanAtTheNextStart() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var history: ScanHistory? = try ScanHistory(folder: folder)
        let id = try await history!.add(page())
        _ = try await history!.export(id, as: .pdf)
        let before = try files()
        history = nil
        try Data("half".utf8).write(to: folder.appendingPathComponent("lost.jpeg"))
        try Data("mine".utf8).write(to: folder.appendingPathComponent("notes.txt"))   // not ours, stays
        _ = try ScanHistory(folder: folder)
        #expect(try files() == before.union(["notes.txt"]))
    }

    /// Two screens of an app can each have a history of the same folder. Opening one must not disturb the other.
    @Test func openingAgainDoesNotSweepAwayAScanThatIsBeingSaved() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let history = try ScanHistory(folder: folder), small = ScannedPage(image: Pictures.sheet([], width: 60, height: 90))
        let other = Task.detached { [folder] in
            while !Task.isCancelled { _ = try ScanHistory(folder: folder) }
        }
        for _ in 0..<300 { try await history.add(small) }
        other.cancel()
        try await other.value
        let entries = try await history.entries(limit: 1000)
        #expect(entries.count == 300)
        #expect(entries.allSatisfy { FileManager.default.fileExists(atPath: $0.picture!.path) })
    }

    @Test func aScanDeletedWhileItIsExportedElsewhereLeavesNothingBehind() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let history = try ScanHistory(folder: folder), other = try ScanHistory(folder: folder)
        let small = ScannedPage(image: Pictures.sheet([], width: 60, height: 90))
        for round in 0..<150 {
            let id = try await history.add(small)
            // Ends with nil or, when the scan goes in the middle of it, with an error.
            let export = Task.detached { while try await other.export(id, as: .png) != nil {} }
            try await Task.sleep(for: .microseconds(round * 20))
            try await history.delete(id)
            _ = await export.result
        }
        #expect(try files().isEmpty)
    }

    @Test func aScanThatCannotBeSavedLeavesNothingBehind() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let history = try ScanHistory(folder: folder)
        try await history.add(page())
        var db: OpaquePointer?
        sqlite3_open(folder.appendingPathComponent("scans.sqlite").path, &db)
        defer { sqlite3_close(db) }
        #expect(sqlite3_exec(db, "ALTER TABLE scans RENAME TO away", nil, nil, nil) == SQLITE_OK)
        await #expect(throws: ScanError.self) { try await history.add(page()) }
        #expect(try files().count == 1)
        #expect(sqlite3_exec(db, "ALTER TABLE away RENAME TO scans", nil, nil, nil) == SQLITE_OK)   // nobody holds the lock
        try await history.add(page())
        #expect(try await history.entries().count == 2)
    }

    @Test func aBrokenFileIsAnErrorAndStaysWhereItIs() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("scans.sqlite"), junk = Data(repeating: 7, count: 5000)
        try junk.write(to: file)
        #expect(throws: ScanError.self) { try ScanHistory(folder: folder) }
        #expect(try Data(contentsOf: file) == junk)
    }
}
