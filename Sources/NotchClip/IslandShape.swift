import SwiftUI

/// The black island: flush with the top of the screen, small concave "shoulders"
/// where it meets the menu bar, and rounded bottom corners.
struct IslandShape: Shape {
    var ear: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(ear, bottomRadius) }
        set { ear = newValue.first; bottomRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let t = max(0, min(ear, w / 4))
        let b = max(0, min(bottomRadius, (w - 2 * t) / 2, h - t))
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + t, y: rect.minY + t), control: CGPoint(x: rect.minX + t, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + t, y: rect.minY + h - b))
        p.addQuadCurve(to: CGPoint(x: rect.minX + t + b, y: rect.minY + h), control: CGPoint(x: rect.minX + t, y: rect.minY + h))
        p.addLine(to: CGPoint(x: rect.minX + w - t - b, y: rect.minY + h))
        p.addQuadCurve(to: CGPoint(x: rect.minX + w - t, y: rect.minY + h - b), control: CGPoint(x: rect.minX + w - t, y: rect.minY + h))
        p.addLine(to: CGPoint(x: rect.minX + w - t, y: rect.minY + t))
        p.addQuadCurve(to: CGPoint(x: rect.minX + w, y: rect.minY), control: CGPoint(x: rect.minX + w - t, y: rect.minY))
        p.closeSubpath()
        return p
    }
}
