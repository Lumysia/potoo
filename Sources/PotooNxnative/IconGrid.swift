import Foundation

struct IconGrid: Equatable {
    struct Point: Equatable {
        var x: Double
        var y: Double
    }

    static let reference = 1024.0
    static let inset = 100.0
    static let cornerExtent = 216.0 / 824.0
    static let cornerExponent = 2.4
    static let shadowOffset = 8.0
    static let shadowBlur = 32.0
    static let shadowOpacity = 0.25
    static let pointsPerCorner = 24
    static let iconset: [(name: String, side: Int)] = [16, 32, 128, 256, 512].flatMap { side in
        [("icon_\(side)x\(side).png", side), ("icon_\(side)x\(side)@2x.png", side * 2)]
    }

    let side: Double

    var scale: Double { side / Self.reference }
    var tileOrigin: Double { (Self.inset * scale).rounded() }
    var tileSide: Double { side - 2 * tileOrigin }
    var shadowOffset: Double { Self.shadowOffset * scale }
    var shadowBlur: Double { Self.shadowBlur * scale }

    var outline: [Point] {
        let half = tileSide / 2
        let center = tileOrigin + half
        let extent = tileSide * Self.cornerExtent
        let reach = half - extent
        let exponent = 2 / Self.cornerExponent
        return [(1.0, 1.0), (-1.0, 1.0), (-1.0, -1.0), (1.0, -1.0)].enumerated().flatMap { quadrant, signs in
            (0...Self.pointsPerCorner).map { step in
                let along = Double(step) / Double(Self.pointsPerCorner) * Double.pi / 2
                let angle = quadrant.isMultiple(of: 2) ? along : Double.pi / 2 - along
                let x = reach + extent * pow(cos(angle), exponent)
                let y = reach + extent * pow(sin(angle), exponent)
                return Point(x: center + signs.0 * x, y: center + signs.1 * y)
            }
        }
    }

    func fill(width: Double, height: Double) -> (x: Double, y: Double, width: Double, height: Double) {
        let factor = max(tileSide / width, tileSide / height)
        let drawn = (width: width * factor, height: height * factor)
        return (tileOrigin + (tileSide - drawn.width) / 2, tileOrigin + (tileSide - drawn.height) / 2, drawn.width, drawn.height)
    }

    static func isFullBleed(rgba: [UInt8], side: Int) -> Bool {
        guard side > 0, rgba.count >= side * side * 4 else { return false }
        let patch = max(1, side / 50)
        let corners = [0, side - patch]
        return corners.allSatisfy { top in
            corners.allSatisfy { left in
                (top..<(top + patch)).allSatisfy { y in
                    (left..<(left + patch)).allSatisfy { x in rgba[(y * side + x) * 4 + 3] >= 250 }
                }
            }
        }
    }
}
