import Foundation

/// A cross-section of the neck and board at one place along the neck, for drawing: y across (bass +), z up,
/// the gluing face at z = 0.
public struct NeckSection: Sendable {
    public typealias P = SIMD2<Double>
    public var x: Double
    /// Fret number of the section (fractional).
    public var fret: Double
    /// The neck's outline: up the treble side wall, across the gluing face, down the bass side, back along the
    /// carve to the start.
    public var neck: [P]
    /// The board's outline (its radiused top and flat underside).
    public var board: [P]
    /// Channels cut into the neck here (truss rod, carbon fibre, recesses), as rectangles in y and z.
    public var channels: [(name: String, y0: Double, y1: Double, z0: Double, z1: Double)]
    /// Board half-width, depth with the board and without it on the centre line, deepest point, shoulder depth.
    public var halfWidth: Double
    public var depthWithBoard: Double
    public var depthNeck: Double
    public var maxDepthWithBoard: Double
    public var boardThickness: Double
    public var shoulder: Double
}

extension NeckModel {
    /// X of a fret, fractional frets allowed (0 is the nut).
    public func xOfFret(_ f: Double) -> Double { fretX(f) }

    /// Fret number at x.
    public func fretAt(_ x: Double) -> Double {
        let L = board.params.scaleLength, d = board.xNut - x
        guard d < L - 1e-6 else { return 99 }
        return 12 * log2(L / (L - d))
    }

    /// The section at fret `fret`, sampled across with `samples` points on each side.
    public func section(fret: Double, samples: Int = 60) -> NeckSection {
        let x = fretX(fret)
        let hw = carveHalfWidth(x)
        var back: [P] = []
        for i in 0...(2 * samples) {
            // Closer spacing toward the edges, where the curve turns fastest.
            let u = Double(i - samples) / Double(samples)
            let y = hw * sin(u * .pi / 2)
            back.append(P(y, -depth(x, y)))
        }
        let neck: [P] = [P(-hw, 0), P(hw, 0)] + back.reversed()
        let bt = board.params.thickness
        let bw = board.outlineHalfWidth(at: x)
        var top: [P] = []
        for i in 0...40 {
            let y = -bw + 2 * bw * Double(i) / 40
            top.append(P(y, board.topZ(x: x, y: y)))
        }
        let boardPts = [P(-bw, 0)] + top + [P(bw, 0)]
        var ch: [(String, Double, Double, Double, Double)] = []
        for pk in pockets where x > pk.x0 && x < pk.x1 {
            let bottom = pk.through ? -depth(x, 0) : -pk.depth
            ch.append((pk.name, max(-hw, pk.y0), min(hw, pk.y1), bottom, 0))
        }
        let centre = depth(x, 0)
        let deepest = back.map { -$0.y }.max() ?? centre
        return NeckSection(x: x, fret: fret, neck: neck, board: boardPts, channels: ch, halfWidth: hw,
                           depthWithBoard: centre + bt, depthNeck: centre, maxDepthWithBoard: deepest + bt,
                           boardThickness: bt, shoulder: depth(x, hw))
    }
}
