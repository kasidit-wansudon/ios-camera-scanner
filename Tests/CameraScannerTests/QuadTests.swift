import CoreGraphics
import Testing
@testable import CameraScanner

@Suite struct QuadTests {
    static let portrait = CGSize(width: 3000, height: 4000)

    @Test func sortsCornersGivenInAnyOrder() {
        let expected = rect(0.2, 0.1, 0.5, 0.7)
        let c = expected.corners
        for order in [[2, 0, 3, 1], [3, 2, 1, 0], [1, 3, 0, 2]] { #expect(Quad(corners: order.map { c[$0] }) == expected) }
        #expect(expected.topLeft == CGPoint(x: 0.2, y: 0.1))
        #expect(expected.topRight.x > expected.topLeft.x && expected.bottomLeft.y > expected.topLeft.y)
        #expect(abs(expected.area - 0.35) < 1e-9)
    }

    @Test func rejectsShapesThatNoSheetCanHave() {
        let dent = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0.3, y: 0.3), CGPoint(x: 0, y: 1)]
        #expect(Quad(corners: dent) == nil)
        #expect(Quad(corners: (0..<4).map { CGPoint(x: Double($0), y: Double($0)) }) == nil)
        #expect(Quad(corners: [CGPoint(x: Double.nan, y: 0)] + dent.dropFirst()) == nil)
        #expect(Quad(corners: Array(dent.prefix(3))) == nil)
    }

    /// Turned around two axes, the focal length follows from the picture, whatever the lens.
    @Test(arguments: [(30.0, 25.0, 5.0, 0.72), (-25, 35, -12, 0.72), (40, -20, 20, 0.72), (30, 25, 0, 1.5), (35, 30, 8, 0.55)])
    func recoversTheShapeOfATiltedSheet(pitch: Double, yaw: Double, roll: Double, focal: Double) {
        for ratio in [210.0 / 297, 85.6 / 54, 1.0] {
            let seen = Pictures.corners(ratio: ratio, picture: Self.portrait, pitch: pitch, yaw: yaw, roll: roll, focal: focal)
            #expect(abs(seen.aspectRatio(in: Self.portrait) / ratio - 1) < 0.005)
        }
    }

    /// Tilted around one axis only, the usual focal length of a phone is assumed. Measuring edges is off by far more.
    @Test(arguments: [15.0, 30, 45])
    func aPhoneTiltedForward(pitch: Double) {
        let a4 = 210.0 / 297
        let seen = Pictures.corners(ratio: a4, picture: Self.portrait, pitch: pitch, yaw: 0, roll: 0)
        #expect(abs(seen.aspectRatio(in: Self.portrait) / a4 - 1) < 0.03)
    }

    /// Detection is never exact. Three pixels per corner must not throw the result far off, at no angle.
    @Test func smallErrorsInTheCornersStaySmall() {
        let a4 = 210.0 / 297
        for (pitch, yaw) in [(0.0, 0.0), (2, 1), (10, 3), (25, 0.5), (30, 20), (1, 30), (15, 10)] {
            let exact = Pictures.corners(ratio: a4, picture: Self.portrait, pitch: pitch, yaw: yaw, roll: 2)
            for signs in 0..<256 {
                let moved = exact.corners.enumerated().map { index, p in
                    CGPoint(x: p.x + (signs >> index & 1 == 0 ? 3 : -3) / Self.portrait.width,
                            y: p.y + (signs >> (index + 4) & 1 == 0 ? 3 : -3) / Self.portrait.height)
                }
                let ratio = Quad(corners: moved)!.aspectRatio(in: Self.portrait)
                #expect(abs(ratio / a4 - 1) < 0.03, "pitch \(pitch), yaw \(yaw), signs \(signs)")
            }
        }
    }

    @Test func placesTheOutlineOverAPreviewThatIsCutOff() {
        // 3:4 shown in 1:2, so a third of the width is outside: 375 wide, 500 high, 62.5 hidden on each side.
        let points = rect(0, 0, 1, 1).points(for: CGSize(width: 3000, height: 4000), filling: CGSize(width: 250, height: 500))
        #expect(points == [CGPoint(x: -62.5, y: 0), CGPoint(x: 312.5, y: 0), CGPoint(x: 312.5, y: 500), CGPoint(x: -62.5, y: 500)])
    }
}
