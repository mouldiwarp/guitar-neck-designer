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
        return [paddle, threeThree, six] + gm4(a: a, ledge: L) + [threePlusThree(a: a, ledge: L)]
    }

    /// The GM4 headstock (gm4-type-v1-alternate-truss-rod.FCStd): six in line, a straight bass edge carrying the
    /// tuners, with the low E tuner nearest the nut so every string runs straight from the nut to its post.
    /// Reverse is the same shape mirrored: tuners on the treble side, high E nearest the nut.
    /// A ring from a CAD outline drawn from u = 0 (the nut end) round the tip: the curves that leave the neck
    /// edges are moved out (or in) to meet this neck's half-width `a`, fading away over the first 35 mm.
    static func cadRing(_ cad: [P], a: Double, ledge L: Double) -> [P] {
        let w = cad[0].y.magnitude
        func fit(_ q: P) -> P {
            let fade = 1 - smooth(q.x / 35)
            return P(q.x + L, q.y + (q.y < 0 ? -1 : 1) * (a - w) * fade)
        }
        return [P(-5, -a)] + (L > 0 ? [P(0, -a)] : []) + cad.map(fit) + (L > 0 ? [P(0, a)] : []) + [P(-5, a)]
    }

    /// The 3+3 headstock (CAD folder "3+3-Headstock", body V2): symmetric, drawn for a 43 mm nut,
    /// 150.5 mm long and 94 mm wide, with 6 mm tuner holes as drawn.
    static func threePlusThree(a: Double, ledge L: Double) -> HeadstockShape {
        HeadstockShape(id: "builtin.threePlusThreeCAD", name: "3+3 (CAD)", outline: cadRing(h33Outline, a: a, ledge: L),
                       holes: h33Tuners.map { HeadstockShape.Hole(center: P($0.x + L, $0.y), diameter: 6) })
    }

    static let h33Tuners: [P] = [P(52.12, -25.27), P(88.62, -15.27), P(125.12, -12.06),
                                 P(52.12, 25.27), P(88.62, 15.27), P(125.12, 12.06)]

    /// 3+3 outline beyond the nut end, from the treble side round the tip to the bass side (u along, v across).
    static let h33Outline: [P] = [
        P(0.00, -21.50), P(1.81, -21.72), P(3.62, -22.02), P(5.41, -22.38), P(7.19, -22.82), P(8.95, -23.32),
        P(10.68, -23.90), P(12.39, -24.54), P(14.08, -25.25), P(15.73, -26.03), P(17.36, -26.88), P(18.94, -27.79),
        P(20.49, -28.75), P(22.01, -29.79), P(23.47, -30.88), P(24.90, -32.02), P(26.28, -33.23), P(27.60, -34.48),
        P(28.88, -35.79), P(30.11, -37.15), P(31.28, -38.56), P(32.39, -40.01), P(33.44, -41.50), P(34.44, -43.04),
        P(35.37, -44.61), P(36.63, -47.00), P(40.14, -45.33), P(43.69, -43.73), P(47.26, -42.19), P(50.86, -40.72),
        P(54.49, -39.32), P(58.14, -37.99), P(61.82, -36.72), P(65.52, -35.53), P(69.24, -34.40), P(72.99, -33.34),
        P(76.75, -32.36), P(80.53, -31.44), P(84.32, -30.60), P(88.14, -29.82), P(91.96, -29.12), P(95.80, -28.49),
        P(99.65, -27.93), P(103.51, -27.44), P(107.38, -27.03), P(111.25, -26.68), P(115.13, -26.41), P(119.01, -26.22),
        P(122.90, -26.09), P(126.79, -26.04), P(130.68, -26.06), P(134.57, -26.15), P(138.45, -26.32), P(142.33, -26.56),
        P(147.50, -26.99), P(147.09, -25.42), P(146.76, -23.84), P(146.50, -22.24), P(146.31, -20.63), P(146.19, -19.02),
        P(146.14, -17.40), P(146.17, -15.78), P(146.27, -14.16), P(146.44, -12.55), P(146.68, -10.96), P(147.00, -9.37),
        P(147.38, -7.79), P(147.84, -6.24), P(148.37, -4.71), P(148.96, -3.20), P(149.62, -1.73), P(150.50, -0.00),
        P(149.76, 1.44), P(149.09, 2.91), P(148.48, 4.41), P(147.94, 5.94), P(147.47, 7.49), P(147.07, 9.06),
        P(146.74, 10.64), P(146.48, 12.24), P(146.29, 13.85), P(146.18, 15.46), P(146.14, 17.08), P(146.17, 18.70),
        P(146.28, 20.32), P(146.45, 21.93), P(146.70, 23.53), P(147.02, 25.11), P(147.50, 26.99), P(143.62, 26.66),
        P(139.75, 26.39), P(135.86, 26.20), P(131.97, 26.08), P(128.08, 26.04), P(124.19, 26.07), P(120.31, 26.17),
        P(116.42, 26.34), P(112.54, 26.59), P(108.66, 26.91), P(104.79, 27.30), P(100.93, 27.76), P(97.08, 28.29),
        P(93.24, 28.90), P(89.41, 29.58), P(85.59, 30.33), P(81.79, 31.15), P(78.00, 32.05), P(74.24, 33.01),
        P(70.49, 34.04), P(66.76, 35.15), P(63.05, 36.32), P(59.36, 37.56), P(55.70, 38.87), P(52.06, 40.25),
        P(48.45, 41.70), P(44.87, 43.21), P(41.32, 44.79), P(36.63, 47.00), P(35.79, 45.37), P(34.89, 43.78),
        P(33.92, 42.23), P(32.90, 40.72), P(31.81, 39.24), P(30.67, 37.81), P(29.47, 36.43), P(28.22, 35.10),
        P(26.92, 33.82), P(25.56, 32.59), P(24.16, 31.41), P(22.71, 30.30), P(21.22, 29.24), P(19.69, 28.24),
        P(18.12, 27.30), P(16.51, 26.43), P(14.87, 25.62), P(13.20, 24.88), P(11.50, 24.20), P(9.78, 23.59),
        P(8.03, 23.05), P(6.26, 22.58), P(4.48, 22.18), P(2.68, 21.85), P(0.00, 21.50)
    ]

    static func gm4(a: Double, ledge L: Double) -> [HeadstockShape] {
        // From the nut end of the board, as drawn for a 22.5 mm half-width at the nut; the curves that leave the
        // neck edges are moved out (or in) to meet this neck's width, fading away over the first 35 mm.
        let ring = cadRing(gm4Outline, a: a, ledge: L)
        let holes = gm4Tuners.map { HeadstockShape.Hole(center: P($0.x + L, $0.y), diameter: 7.5) }
        let normal = HeadstockShape(id: "builtin.gm4", name: "GM4", outline: ring, holes: holes)
        let reverse = HeadstockShape(id: "builtin.gm4Reverse", name: "GM4 reverse",
                                     outline: ring.map { P($0.x, -$0.y) },
                                     holes: holes.map { HeadstockShape.Hole(center: P($0.center.x, -$0.center.y), diameter: $0.diameter) })
        return [normal, reverse]
    }

    /// GM4 tuner holes (7.5 mm), 22.6 mm apart along a line parallel to the bass edge.
    static let gm4Tuners: [P] = [P(35, 20.92), P(57.6, 12.84), P(80.2, 4.76), P(102.8, -3.31), P(125.4, -11.39), P(148, -19.47)]

    /// GM4 outline beyond the nut end, from the treble side round the tip to the bass side (u along, v across).
    static let gm4Outline: [P] = [
        P(0.00, -22.50), P(2.41, -22.57), P(4.81, -22.79), P(7.20, -23.15), P(9.56, -23.66),
        P(11.88, -24.30), P(14.16, -25.09), P(16.39, -26.01), P(18.56, -27.06), P(20.66, -28.25), P(22.69, -29.55),
        P(24.63, -30.98), P(26.48, -32.52), P(28.24, -34.17), P(29.90, -35.93), P(31.45, -37.78), P(32.88, -39.72),
        P(34.19, -41.74), P(35.38, -43.84), P(36.44, -46.01), P(37.24, -47.90), P(43.88, -46.13), P(50.27, -44.58),
        P(56.41, -43.25), P(62.33, -42.11), P(68.02, -41.17), P(74.19, -40.33), P(79.43, -39.78), P(84.47, -39.40),
        P(89.32, -39.18), P(93.98, -39.12), P(98.46, -39.20), P(102.77, -39.44), P(105.99, -39.71),
        P(110.01, -40.19), P(113.88, -40.80), P(117.60, -41.53), P(121.18, -42.39), P(124.62, -43.36),
        P(127.94, -44.45), P(132.06, -46.04), P(135.10, -47.39), P(138.02, -48.86), P(140.84, -50.43),
        P(143.55, -52.11), P(146.16, -53.90), P(147.84, -55.15), P(151.79, -53.57), P(155.35, -51.99),
        P(158.45, -50.45), P(161.45, -48.79), P(163.97, -47.20), P(166.21, -45.62), P(166.91, -45.09),
        P(168.79, -43.52), P(170.42, -41.95), P(171.83, -40.39), P(172.55, -39.48), P(173.64, -37.94),
        P(174.35, -36.75), P(175.12, -35.20), P(175.73, -33.65), P(176.18, -32.09), P(176.36, -31.25),
        P(176.59, -29.67), P(176.67, -28.06), P(176.65, -27.06), P(176.46, -25.07), P(176.13, -23.36),
        P(175.64, -21.56), P(175.00, -19.74), P(174.19, -17.85), P(173.19, -15.90), P(171.41, -12.97),
        P(25.87, 39.05), P(24.95, 37.23), P(23.91, 35.48), P(22.74, 33.82), P(21.45, 32.24), P(20.06, 30.75),
        P(18.56, 29.37), P(16.97, 28.10), P(15.29, 26.95), P(13.54, 25.92), P(11.71, 25.02), P(9.83, 24.25),
        P(7.90, 23.62), P(5.92, 23.12), P(3.92, 22.77), P(1.89, 22.56), P(0.00, 22.50)
    ]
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
