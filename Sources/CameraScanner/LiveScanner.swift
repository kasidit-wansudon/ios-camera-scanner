import Foundation

public enum ScanEvent: Sendable {
    /// The outline to draw over the preview, or nil when there is no paper in view.
    case outline(Quad?)
    /// A code, once each time it comes into view.
    case code(Barcode)
    /// A page, taken by itself when the paper lay still.
    case page(ScannedPage)
}

/// Turns a stream of camera frames into scans.
///
/// It decides by the time written on the frames, never by the clock, so the same frames always give the same result.
/// Reading a page can take longer than any of the times below. What nobody looked at in the meantime counts neither as
/// seen nor as gone: only a frame without the code or the paper starts the time after which it is gone.
public struct LiveScanner: Sendable {
    public enum Target: Sendable { case codes, documents }

    public var targets: Set<Target>
    /// At most one frame per interval is looked at. The rest is dropped, which keeps the phone cool.
    public var interval: TimeInterval = 0.1
    /// So many failures in a row end the stream with the error; a single bad frame is skipped.
    public var toleratedFailures = 10
    public var codeRule = CodeRule()
    public var steadyRule = SteadyRule()

    private let recognizer: any Recognizer
    private let documents: DocumentScanner

    public init(_ targets: Set<Target>, recognizer: any Recognizer = VisionRecognizer(), look: DocumentScanner.Look = .paper) {
        (self.targets, self.recognizer) = (targets, recognizer)
        documents = DocumentScanner(recognizer: recognizer, look: look)
    }

    /// Ends when the frames end. Cancelling the task that reads the events stops the work.
    public func events(from frames: AsyncStream<Frame>) -> AsyncThrowingStream<ScanEvent, any Error> {
        AsyncThrowingStream { output in
            let work = Task {
                do {
                    try await run(frames) { output.yield($0) }
                    output.finish()
                } catch { output.finish(throwing: error) }
            }
            output.onTermination = { _ in work.cancel() }
        }
    }

    private func run(_ frames: AsyncStream<Frame>, send: (ScanEvent) -> Void) async throws {
        var codes = CodeFilter(rule: codeRule), steady = SteadyFilter(rule: steadyRule)
        var last = -TimeInterval.infinity, failures = 0, outlineShown = false
        for await frame in frames where frame.time - last >= interval {
            last = frame.time
            do {
                if targets.contains(.codes) {
                    codes.pass(try await recognizer.barcodes(in: frame), at: frame.time).forEach { send(.code($0)) }
                }
                if targets.contains(.documents) {
                    let outline = try await recognizer.outline(in: frame)
                    if outline != nil || outlineShown { send(.outline(outline)) }
                    outlineShown = outline != nil
                    if let still = steady.pass(outline, at: frame.time) {
                        do {
                            send(.page(try await documents.scan(frame, outline: still)))
                        } catch {
                            steady = SteadyFilter(rule: steadyRule)   // this page is still wanted
                            throw error
                        }
                    }
                }
                failures = 0
            } catch {
                failures += 1
                if failures > toleratedFailures { throw error }
            }
        }
    }
}

/// When a code counts as seen.
public struct CodeRule: Sendable {
    /// Bar codes without strong error correction are misread now and then, but rarely twice the same way.
    public var sightings = 2
    /// After so many seconds out of view, a code is reported again when it comes back.
    public var forgetAfter: TimeInterval = 2
    public init() {}
}

struct CodeFilter {
    struct Key: Hashable { let text, symbology: String }
    let rule: CodeRule
    private(set) var seen: [Key: (count: Int, missingSince: TimeInterval?)] = [:]

    init(rule: CodeRule) { self.rule = rule }

    mutating func pass(_ codes: [Barcode], at time: TimeInterval) -> [Barcode] {
        var inThisFrame: Set<Key> = []   // the same label can be on ten boxes
        seen = seen.filter { time - ($0.value.missingSince ?? time) <= rule.forgetAfter }
        let new = codes.filter { code in
            let key = Key(text: code.text, symbology: code.symbology.rawValue)
            guard inThisFrame.insert(key).inserted else { return false }
            let count = (seen[key]?.count ?? 0) + 1
            seen[key] = (count, nil)
            return count == max(1, rule.sightings)
        }
        for (key, value) in seen where value.missingSince == nil && !inThisFrame.contains(key) { seen[key]!.missingSince = time }
        return new
    }
}

/// When a sheet lies still enough to be taken without pressing a button.
public struct SteadyRule: Sendable {
    /// How far a corner may move, as a share of the picture.
    public var tolerance: CGFloat = 0.02
    /// How long all corners have to stay within the tolerance.
    public var hold: TimeInterval = 0.8
    /// Smaller sheets are too far away to be read.
    public var minimumArea: CGFloat = 0.15
    /// Detection misses a frame sometimes. Up to this long without an outline changes nothing.
    public var gap: TimeInterval = 0.35
    public init() {}
}

struct SteadyFilter {
    let rule: SteadyRule
    /// Movement is measured from the first outline, not from the one before: otherwise a slow drift looks still.
    private var anchor: (outline: Quad, since: TimeInterval)?
    private var missingSince: TimeInterval?
    private var taken = false   // one page per rest; moving or removing the paper starts over

    init(rule: SteadyRule) { self.rule = rule }

    mutating func pass(_ outline: Quad?, at time: TimeInterval) -> Quad? {
        if let missingSince, time - missingSince > rule.gap { (anchor, taken) = (nil, false) }
        guard let outline else {
            missingSince = missingSince ?? time
            return nil
        }
        missingSince = nil
        guard outline.area >= rule.minimumArea else {
            (anchor, taken) = (nil, false)
            return nil
        }
        guard let anchor, anchor.outline.distance(to: outline) <= rule.tolerance else {
            (self.anchor, taken) = ((outline, time), false)
            return nil
        }
        guard !taken, time - anchor.since >= rule.hold else { return nil }
        taken = true
        return outline
    }
}
