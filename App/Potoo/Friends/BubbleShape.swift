import SwiftUI

/// A message bubble: a rounded body with the small tail Messages draws on the last bubble of a
/// run. The shape always keeps `tailWidth` free on the sender's side, tail or not, so every
/// bubble of a run lines up.
nonisolated struct BubbleShape: Shape {
    static let tailWidth: CGFloat = 6

    let isMine: Bool
    let hasTail: Bool
    var radius: CGFloat = 18

    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.minX, y: rect.minY, width: rect.width - Self.tailWidth, height: rect.height)
        let r = min(radius, body.height / 2, body.width / 2)
        let k: CGFloat = 0.5523 * r
        var path = Path()
        path.move(to: CGPoint(x: body.minX + r, y: body.minY))
        path.addLine(to: CGPoint(x: body.maxX - r, y: body.minY))
        path.addCurve(to: CGPoint(x: body.maxX, y: body.minY + r), control1: CGPoint(x: body.maxX - r + k, y: body.minY), control2: CGPoint(x: body.maxX, y: body.minY + r - k))
        if hasTail {
            let tip = CGPoint(x: body.maxX + Self.tailWidth, y: body.maxY)
            path.addLine(to: CGPoint(x: body.maxX, y: body.maxY - 12))
            path.addCurve(to: tip, control1: CGPoint(x: body.maxX, y: body.maxY - 4), control2: CGPoint(x: body.maxX + 1.5, y: body.maxY - 0.5))
            path.addCurve(to: CGPoint(x: body.maxX - 8, y: body.maxY), control1: CGPoint(x: body.maxX + Self.tailWidth - 2.5, y: body.maxY + 0.5), control2: CGPoint(x: body.maxX - 3, y: body.maxY))
        } else {
            path.addLine(to: CGPoint(x: body.maxX, y: body.maxY - r))
            path.addCurve(to: CGPoint(x: body.maxX - r, y: body.maxY), control1: CGPoint(x: body.maxX, y: body.maxY - r + k), control2: CGPoint(x: body.maxX - r + k, y: body.maxY))
        }
        path.addLine(to: CGPoint(x: body.minX + r, y: body.maxY))
        path.addCurve(to: CGPoint(x: body.minX, y: body.maxY - r), control1: CGPoint(x: body.minX + r - k, y: body.maxY), control2: CGPoint(x: body.minX, y: body.maxY - r + k))
        path.addLine(to: CGPoint(x: body.minX, y: body.minY + r))
        path.addCurve(to: CGPoint(x: body.minX + r, y: body.minY), control1: CGPoint(x: body.minX, y: body.minY + r - k), control2: CGPoint(x: body.minX + r - k, y: body.minY))
        path.closeSubpath()
        if isMine { return path }
        return path.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rect.minX + rect.maxX, ty: 0))
    }
}
