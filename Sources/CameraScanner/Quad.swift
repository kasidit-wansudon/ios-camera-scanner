import CoreGraphics

/// Four corners of a sheet of paper in a picture. Coordinates run from 0 to 1 with the origin at the top left,
/// like in SwiftUI (Vision counts from the bottom left).
public struct Quad: Sendable, Equatable {
    public let topLeft, topRight, bottomRight, bottomLeft: CGPoint

    /// Takes the corners in any order. Returns nil when they do not form a convex shape.
    public init?(corners: [CGPoint]) {
        guard corners.count == 4, corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        let center = CGPoint(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4)
        let clockwise = corners.sorted { atan2($0.y - center.y, $0.x - center.x) < atan2($1.y - center.y, $1.x - center.x) }
        let first = clockwise.indices.min { clockwise[$0].x + clockwise[$0].y < clockwise[$1].x + clockwise[$1].y }!
        let c = (0..<4).map { clockwise[(first + $0) % 4] }
        for i in 0..<4 where cross(c[i], c[(i + 1) % 4], c[(i + 2) % 4]) <= 1e-9 { return nil }
        (topLeft, topRight, bottomRight, bottomLeft) = (c[0], c[1], c[2], c[3])
    }

    public var corners: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }

    /// Share of the picture that is covered, 0 to 1.
    public var area: CGFloat {
        zip(corners, corners.dropFirst() + [topLeft]).map { $0.x * $1.y - $1.x * $0.y }.reduce(0, +) / 2
    }

    /// The largest distance any corner has moved.
    public func distance(to other: Quad) -> CGFloat {
        zip(corners, other.corners).map { hypot($0.x - $1.x, $0.y - $1.y) }.max()!
    }

    /// The corners in a view that shows the picture with `resizeAspectFill`, which cuts off what does not fit.
    public func points(for picture: CGSize, filling view: CGSize) -> [CGPoint] {
        let scale = max(view.width / picture.width, view.height / picture.height)
        let shown = CGSize(width: picture.width * scale, height: picture.height * scale)
        return corners.map {
            CGPoint(x: $0.x * shown.width - (shown.width - view.width) / 2,
                    y: $0.y * shown.height - (shown.height - view.height) / 2)
        }
    }

    /// Width divided by height of the real sheet, not of its picture.
    ///
    /// A tilted sheet looks shorter than it is, so measuring its edges gives the wrong shape. But the four corners of
    /// a rectangle also tell the focal length of the lens, and with it the true ratio (Zhang and He, "Whiteboard
    /// scanning and image enhancement", 2007), as long as the picture was not cropped.
    ///
    /// The paper's formula breaks down when the sheet is tilted around one axis only, which is how people hold a
    /// phone: a corner that is off by a pixel then changes the result completely. So the usual focal length of a phone
    /// camera pulls on the solution, weakly enough not to matter when the picture itself has the answer.
    public func aspectRatio(in picture: CGSize) -> CGFloat {
        typealias V = SIMD3<Double>
        func ray(_ p: CGPoint) -> V { V((p.x - 0.5) * picture.width, (p.y - 0.5) * picture.height, 1) }
        func cross(_ a: V, _ b: V) -> V { V(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }
        func dot(_ a: V, _ b: V) -> Double { (a * b).sum() }

        let (m1, m2, m3, m4) = (ray(topLeft), ray(topRight), ray(bottomLeft), ray(bottomRight))
        let across = dot(cross(m1, m4), m3) / dot(cross(m2, m4), m3) * m2 - m1
        let down = dot(cross(m1, m4), m2) / dot(cross(m3, m4), m2) * m3 - m1

        let usual = 0.75 * max(picture.width, picture.height)
        func length(_ v: V, _ focal: Double) -> Double { ((v.x * v.x + v.y * v.y) / (focal * focal) + v.z * v.z).squareRoot() }

        // The edges meet at a right angle: flat + deep * x = 0, where x is (focal / usual) squared. Solved by least
        // squares together with "x is about 1", which has the weight `pull`.
        let scale = length(across, usual) * length(down, usual)
        let flat = (across.x * down.x + across.y * down.y) / (usual * usual) / scale
        let deep = across.z * down.z / scale
        let pull = 1e-4
        let focal = usual * max(0.2, (pull - flat * deep) / (pull + deep * deep)).squareRoot()
        return length(across, focal) / length(down, focal)
    }
}

private func cross(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
    (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
}
