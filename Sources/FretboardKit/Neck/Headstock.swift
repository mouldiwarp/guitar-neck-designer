import Foundation
import simd

/// A headstock outline, drawn on the headstock face. u runs along the neck from the nut end of the board toward
/// the tip, v across it (positive on the bass side), in mm. The outline is closed and counter-clockwise; the part
/// with u >= 0 is used, joined to the neck at u = 0.
public struct HeadstockShape: Sendable, Equatable, Identifiable {
    public typealias P = SIMD2<Double>

    public struct Hole: Sendable, Equatable {
        public var center: P
        /// Diameter from the sketch; nil uses the neck's tuner hole diameter.
        public var diameter: Double?
        public init(center: P, diameter: Double? = nil) { self.center = center; self.diameter = diameter }
    }

    public var id: String
    public var name: String
    public var outline: [P]
    public var holes: [Hole]

    public init(id: String, name: String, outline: [P], holes: [Hole] = []) {
        self.id = id; self.name = name; self.holes = holes
        self.outline = Geometry2D.signedArea(outline) < 0 ? outline.reversed() : outline
    }

    /// The shape moved along (`offset`) and across (`shift`) the neck, turned by `rotation` degrees about the
    /// origin, and mirrored across the centre line first if asked.
    public func placed(offset: Double, shift: Double, rotation: Double, mirrored: Bool) -> HeadstockShape {
        let a = rotation * .pi / 180, c = cos(a), s = sin(a)
        func tf(_ p: P) -> P {
            let q = mirrored ? P(p.x, -p.y) : p
            return P(c * q.x - s * q.y + offset, s * q.x + c * q.y + shift)
        }
        var out = HeadstockShape(id: id, name: name, outline: outline.map(tf), holes: holes.map { Hole(center: tf($0.center), diameter: $0.diameter) })
        if mirrored { out.outline.reverse(); out.outline = Geometry2D.signedArea(out.outline) < 0 ? out.outline.reversed() : out.outline }
        return out
    }

    /// The outline beyond the nut end (u >= 0) as an open path from the treble side of u = 0 round to the bass
    /// side. Nil if the shape does not cross u = 0.
    public func chain() -> [P]? {
        let ring = outline
        let n = ring.count
        guard n >= 3 else { return nil }
        // Crossings of u = 0, going outward (u rising) and inward.
        func cross(_ a: P, _ b: P) -> P { let t = (0 - a.x) / (b.x - a.x); return a + (b - a) * t }
        var best: [P]? = nil
        for i in 0..<n {
            let a = ring[i], b = ring[(i + 1) % n]
            guard a.x < 0, b.x >= 0 else { continue }
            // Walk forward from this outward crossing until the outline comes back across u = 0.
            var path = [cross(a, b)]
            var j = (i + 1) % n
            var steps = 0
            while steps < n {
                let p = ring[j], q = ring[(j + 1) % n]
                path.append(p)
                if q.x < 0 { path.append(cross(p, q)); break }
                j = (j + 1) % n; steps += 1
            }
            guard steps < n else { continue }
            // Keep the longest piece (a concave shape may cross u = 0 more than once).
            if best == nil || path.count > best!.count { best = path }
        }
        return best
    }
}

/// The shapes shipped with the app: plain, generic outlines to start from. Imported sketches join them.
public enum HeadstockLibrary {
    public typealias P = SIMD2<Double>

    static func smooth(_ t: Double) -> Double { let c = min(1, max(0, t)); return c * c * (3 - 2 * c) }
    static func flare(_ u: Double, _ u0: Double, _ u1: Double, _ a: Double, _ b: Double) -> Double {
        a + (b - a) * smooth((u - u0) / (u1 - u0))
    }
    static func samples(_ u0: Double, _ u1: Double, step: Double = 2) -> [Double] {
        let n = max(1, Int(ceil((u1 - u0) / step)))
        return (0...n).map { u0 + (u1 - u0) * Double($0) / Double(n) }
    }
    /// Half an ellipse round the tip from (u, vLow) to (u, vHigh), bulging `reach` toward +u.
    static func tip(_ u: Double, _ vLow: Double, _ vHigh: Double, reach: Double) -> [P] {
        let c = (vLow + vHigh) / 2, r = (vHigh - vLow) / 2
        return (1..<24).map { k in
            let a = -Double.pi / 2 + Double.pi * Double(k) / 24
            return P(u + reach * cos(a), c + r * sin(a))
        }
    }
    /// A closed outline from its treble edge v(u) < 0, a tip and its bass edge v(u) > 0, starting a little behind
    /// u = 0 so it always crosses there.
    static func outline(length: Double, treble: (Double) -> Double, bass: (Double) -> Double, tip: [P]) -> [P] {
        let us = [-5.0] + samples(0, length)
        return us.map { P($0, treble($0)) } + tip + us.reversed().map { P($0, bass($0)) }
    }

    /// The built-in shapes for a neck whose half-width at the nut end is `a`, with `ledge` of straight neck first.
    public static func builtins(a: Double, ledge: Double) -> [HeadstockShape] {
        let L = ledge
        // Paddle: flares to a wide, round-ended blank. Room for any tuner layout.
        let paddleW = 42.0, paddleLen = L + 170
        let paddle = HeadstockShape(
            id: "builtin.paddle", name: "Paddle (3+3)",
            outline: outline(length: paddleLen,
                             treble: { -flare($0, L, L + 45, a, paddleW) },
                             bass: { flare($0, L, L + 45, a, paddleW) },
                             tip: tip(paddleLen, -paddleW, paddleW, reach: 22)),
            holes: [60.0, 95, 130].flatMap { u in [HeadstockShape.Hole(center: P(L + u, -30)), HeadstockShape.Hole(center: P(L + u, 30))] })

        // Three and three: wide at the first tuners, narrowing toward a shallow notched top.
        let tl = L + 170.0
        func half(_ u: Double) -> Double { flare(u, L, L + 50, a, 45) - max(0, u - (L + 50)) * 0.06 }
        let e = half(tl)
        let notch: [P] = [P(tl + 5, -e + 6), P(tl + 9, -22), P(tl + 7, -10), P(tl + 4, 0), P(tl + 7, 10), P(tl + 9, 22), P(tl + 5, e - 6)]
        let threeThree = HeadstockShape(
            id: "builtin.threeAndThree", name: "Three + three",
            outline: outline(length: tl, treble: { -half($0) }, bass: { half($0) }, tip: notch),
            holes: [60.0, 93, 126].flatMap { u in [HeadstockShape.Hole(center: P(L + u, -31)), HeadstockShape.Hole(center: P(L + u, 31))] })

        // Six in line: leans to the bass side, tuners in a row, narrowing to a round tip.
        let sl = L + 185.0
        func treble6(_ u: Double) -> Double { -(a + 6 * smooth((u - L) / 40)) + max(0, u - (L + 60)) * 0.1 }
        func bass6(_ u: Double) -> Double { flare(u, L, L + 45, a, 58) }
        let six = HeadstockShape(
            id: "builtin.sixInline", name: "Six in line",
            outline: outline(length: sl, treble: treble6, bass: bass6, tip: tip(sl, treble6(sl), bass6(sl), reach: 20)),
            holes: (0..<6).map { HeadstockShape.Hole(center: P(L + 50 + 25 * Double($0), 34)) })
        return [paddle, threeThree, six]
    }
}

extension HeadstockLibrary {
    /// Every shape on offer for a neck: the built-ins, then `extra` (imported sketches).
    public static func all(board: FretboardLayout, neck: NeckParameters, extra: [HeadstockShape] = []) -> [HeadstockShape] {
        builtins(a: board.taperHalfWidth(at: board.xEnd), ledge: neck.nutLedge) + extra
    }
}

extension NeckModel {
    /// The neck for a board: its mesh and anything worth a warning. Falls back to the first shape if the chosen
    /// headstock is missing (an imported sketch that was deleted, say), and says so.
    public static func build(board: FretboardLayout, neck: NeckParameters, extra: [HeadstockShape] = [],
                             maxEdge: Double = 2) throws -> (mesh: IndexedMesh, warnings: [String]) {
        let shapes = HeadstockLibrary.all(board: board, neck: neck, extra: extra)
        var note: [String] = []
        let shape: HeadstockShape
        if let s = shapes.first(where: { $0.id == neck.headstock }) { shape = s } else {
            shape = shapes[0]
            note.append("The headstock “\(neck.headstock)” was not found; showing \(shape.name).")
        }
        var model = NeckModel(board: board, neck: neck, shape: shape)
        let m = try model.mesh(maxEdge: maxEdge)
        return (m, note + model.warnings)
    }
}
