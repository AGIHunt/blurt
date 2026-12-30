// A flat drawing laid on a face of a rendered object: the projective map from a rectangle (w × h, origin top left) to
// the four corners the face has in the picture. The first run's keyboard is a picture with blank keys; their letters
// (the user's own shortcuts, in their language) and the words on its small screen are drawn live through this
// (BlurtApp KeyboardArt).
import CoreGraphics

public struct QuadMap: Equatable {
    /// x' = (a·x + b·y + c) / (g·x + h·y + 1), y' = (d·x + e·y + f) / (g·x + h·y + 1)
    public let a, b, c, d, e, f, g, h: CGFloat

    /// `quad`: top left, top right, bottom right, bottom left. nil when they don't make a face (fewer than four corners,
    /// three of them on a line).
    public init?(from size: CGSize, to quad: [CGPoint]) {
        guard quad.count == 4, size.width > 0, size.height > 0 else { return nil }
        let p = quad
        let x1 = p[1].x - p[2].x, x2 = p[3].x - p[2].x, x3 = p[0].x - p[1].x + p[2].x - p[3].x
        let y1 = p[1].y - p[2].y, y2 = p[3].y - p[2].y, y3 = p[0].y - p[1].y + p[2].y - p[3].y
        let det = x1 * y2 - x2 * y1
        guard abs(det) > 1e-6 else { return nil }
        let g = (x3 * y2 - x2 * y3) / det, h = (x1 * y3 - x3 * y1) / det
        a = (p[1].x - p[0].x + g * p[1].x) / size.width
        b = (p[3].x - p[0].x + h * p[3].x) / size.height
        c = p[0].x
        d = (p[1].y - p[0].y + g * p[1].y) / size.width
        e = (p[3].y - p[0].y + h * p[3].y) / size.height
        f = p[0].y
        self.g = g / size.width
        self.h = h / size.height
    }

    public func apply(_ p: CGPoint) -> CGPoint {
        let w = g * p.x + h * p.y + 1
        return CGPoint(x: (a * p.x + b * p.y + c) / w, y: (d * p.x + e * p.y + f) / w)
    }
}
