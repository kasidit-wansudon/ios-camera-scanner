import CoreImage
import Foundation
import Testing
@testable import CameraScanner

@Suite struct LiveScannerTests {
    static let blank = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 60, height: 80))

    func frames(_ times: [TimeInterval]) -> AsyncStream<Frame> {
        AsyncStream { stream in
            times.forEach { stream.yield(Frame(Self.blank, time: $0)) }
            stream.finish()
        }
    }
    /// 0, 0.1, 0.2 … without rounding errors that would fall below the interval.
    func times(_ range: Range<Int>) -> [TimeInterval] { range.map { Double($0) * 0.125 } }

    func codes(_ scanner: LiveScanner, _ times: [TimeInterval]) async throws -> [String] {
        try await scanner.events(from: frames(times)).reduce(into: []) { if case .code(let code) = $1 { $0.append(code.text) } }
    }
    func pages(_ scanner: LiveScanner, _ times: [TimeInterval]) async throws -> [Quad?] {
        try await scanner.events(from: frames(times)).reduce(into: []) { if case .page(let page) = $1 { $0.append(page.outline) } }
    }

    // MARK: Codes

    @Test func reportsACodeOncePerVisit() async throws {
        // In view during 0-2 s, away for 3 s, in view again.
        let recognizer = ScriptedRecognizer(barcodes: { $0 < 2 || $0 > 5 ? [Barcode("A", symbology: .qr)] : [] })
        #expect(try await codes(LiveScanner([.codes], recognizer: recognizer), times(0..<56)) == ["A", "A"])
        // A short miss, for example by a hand, is the same visit.
        let blink = ScriptedRecognizer(barcodes: { $0 < 2 || $0 > 3 ? [Barcode("A", symbology: .qr)] : [] })
        #expect(try await codes(LiveScanner([.codes], recognizer: blink), times(0..<56)) == ["A"])
    }

    @Test func ignoresACodeSeenOnlyOnce() async throws {
        let recognizer = ScriptedRecognizer(barcodes: { [Barcode($0 == 0.5 ? "misread" : "right", symbology: .ean13)] })
        #expect(try await codes(LiveScanner([.codes], recognizer: recognizer), times(0..<10)) == ["right"])
    }

    @Test func twoLabelsWithTheSameTextInOneFrameAreOneSighting() async throws {
        let twins = ScriptedRecognizer(barcodes: { $0 == 0 ? [Barcode("A", symbology: .ean13), Barcode("A", symbology: .ean13)] : [] })
        #expect(try await codes(LiveScanner([.codes], recognizer: twins), times(0..<4)) == [])
    }

    @Test func forgetsOldCodes() {
        var filter = CodeFilter(rule: CodeRule())
        for i in 0..<1000 { _ = filter.pass([Barcode("\(i)", symbology: .qr)], at: Double(i)) }
        #expect(filter.seen.count <= 4)
    }

    /// Reading a page takes seconds on an old phone, and no frame is looked at meanwhile.
    @Test func timeWithoutFramesIsNoReasonToReportAnythingAgain() async throws {
        let still = ScriptedRecognizer(outline: { _ in rect(0.2, 0.1, 0.5, 0.7) }, barcodes: { _ in [Barcode("A", symbology: .qr)] })
        let scanner = LiveScanner([.codes, .documents], recognizer: still)
        let pauses = (0..<5).flatMap { round in times(0..<9).map { $0 + Double(round) * 4 } }
        #expect(try await pages(scanner, pauses).count == 1)
        #expect(try await codes(scanner, pauses) == ["A"])
    }

    // MARK: Pages

    @Test func worksOnAPhoneThatManagesTwoFramesASecond() async throws {
        let slow = ScriptedRecognizer(outline: { _ in rect(0.2, 0.1, 0.5, 0.7) })
        #expect(try await pages(LiveScanner([.documents], recognizer: slow), (0..<10).map { Double($0) / 2 }).count == 1)
    }

    @Test func takesOnePageWhenThePaperRests() async throws {
        let recognizer = ScriptedRecognizer(outline: { $0 < 1 ? rect(0.1 + $0 / 4, 0.1, 0.5, 0.7) : rect(0.4, 0.1, 0.5, 0.7) })
        #expect(try await pages(LiveScanner([.documents], recognizer: recognizer), times(0..<14)) == [])
        #expect(try await pages(LiveScanner([.documents], recognizer: recognizer), times(0..<80)) == [rect(0.4, 0.1, 0.5, 0.7)])
    }

    @Test func takesTheNextPageAfterItWasTurned() async throws {
        let turned = ScriptedRecognizer(outline: { (3..<3.5).contains($0) ? rect(0.1, 0.3, 0.5, 0.5) : rect(0.2, 0.1, 0.5, 0.7) })
        #expect(try await pages(LiveScanner([.documents], recognizer: turned), times(0..<56)).count == 2)
        let removed = ScriptedRecognizer(outline: { (3..<3.5).contains($0) ? nil : rect(0.2, 0.1, 0.5, 0.7) })
        #expect(try await pages(LiveScanner([.documents], recognizer: removed), times(0..<56)).count == 2)
        let missedOnce = ScriptedRecognizer(outline: { $0 == 3 ? nil : rect(0.2, 0.1, 0.5, 0.7) })
        #expect(try await pages(LiveScanner([.documents], recognizer: missedOnce), times(0..<56)).count == 1)
    }

    @Test func aSlowDriftIsNotRest() async throws {
        // 0.004 per frame is far below the tolerance, but it adds up.
        let drift = ScriptedRecognizer(outline: { rect(0.1 + $0 * 0.032, 0.1, 0.5, 0.7) })
        #expect(try await pages(LiveScanner([.documents], recognizer: drift), times(0..<40)) == [])
    }

    @Test func leavesPaperThatIsTooFarAway() async throws {
        let far = ScriptedRecognizer(outline: { _ in rect(0.4, 0.4, 0.3, 0.3) })
        #expect(try await pages(LiveScanner([.documents], recognizer: far), times(0..<40)) == [])
    }

    @Test func triesAgainWhenReadingThePageFails() async throws {
        let calls = Counter()
        let recognizer = ScriptedRecognizer(outline: { _ in rect(0.2, 0.1, 0.5, 0.7) },
                                            lines: { if calls.next() == 1 { throw ScanError.renderingFailed } else { [] } })
        #expect(try await pages(LiveScanner([.documents], recognizer: recognizer), times(0..<40)).count == 1)
    }

    @Test func clearsTheOutlineOnce() async throws {
        let recognizer = ScriptedRecognizer(outline: { $0 < 0.3 ? rect(0.4, 0.4, 0.3, 0.3) : nil })
        let shown = try await LiveScanner([.documents], recognizer: recognizer).events(from: frames(times(0..<10)))
            .reduce(into: [Bool]()) { if case .outline(let quad) = $1 { $0.append(quad != nil) } }
        #expect(shown == [true, true, true, false])
    }

    // MARK: Failure, load, cancellation

    @Test func skipsBadFramesButNotABrokenRecognizer() async throws {
        let sometimes = ScriptedRecognizer(barcodes: { time in
            if Int(time * 8) % 4 != 0 { throw ScanError.renderingFailed }
            return [Barcode("A", symbology: .qr)]
        })
        var scanner = LiveScanner([.codes], recognizer: sometimes)
        scanner.toleratedFailures = 3
        #expect(try await codes(scanner, times(0..<40)) == ["A"])

        scanner = LiveScanner([.codes], recognizer: ScriptedRecognizer(barcodes: { _ in throw ScanError.renderingFailed }))
        scanner.toleratedFailures = 3
        await #expect(throws: ScanError.renderingFailed) { try await codes(scanner, times(0..<4)) }
        #expect(try await codes(scanner, times(0..<3)) == [])
    }

    @Test func looksAtNoMoreFramesThanAllowed() async throws {
        let calls = Counter()
        let scanner = LiveScanner([.codes], recognizer: ScriptedRecognizer(barcodes: { _ in _ = calls.next(); return [] }))
        _ = try await codes(scanner, (0..<120).map { Double($0) / 60 })   // two seconds of video
        #expect((15...20).contains(calls.value))
    }

    /// Used the way `ScannerView` uses the camera. A camera that goes on after the screen is gone empties the battery.
    @Test(arguments: [true, false]) func theCameraStopsWhenTheReaderLeaves(whileRecognizing: Bool) async throws {
        let camera = FakeCamera()
        let recognizer = ScriptedRecognizer(barcodes: { _ in
            if whileRecognizing { try await Task.sleep(for: .seconds(600)) }
            return []
        })
        let reader = Task { for try await _ in LiveScanner([.codes], recognizer: recognizer).events(from: await camera.frames()) {} }
        try await eventually { camera.running }
        try await Task.sleep(for: .milliseconds(50))
        #expect(camera.running)
        reader.cancel()
        try await eventually { !camera.running }
    }

    private func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }
}

final class FakeCamera: FrameSource, @unchecked Sendable {
    private let lock = NSLock()
    private var reader: AsyncStream<Frame>.Continuation?
    var running: Bool { lock.withLock { reader != nil } }

    func frames() async -> AsyncStream<Frame> {
        AsyncStream { stream in
            lock.withLock { reader = stream }
            stream.onTermination = { _ in self.lock.withLock { self.reader = nil } }
            stream.yield(Frame(LiveScannerTests.blank, time: 0))
        }
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func next() -> Int { lock.withLock { count += 1; return count } }
}
