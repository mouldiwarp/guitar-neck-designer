import Foundation
import simd

/// The neck as surfaces and an outline, built from the board's layout, the neck settings and a headstock shape.
/// Same frame as the board: x from the heel end of the board toward the nut, y across (bass side positive), z up;
/// the neck's gluing face is z = 0, under the board.
public struct NeckModel {
    public typealias P = SIMD2<Double>

    public let board: FretboardLayout
    public let p: NeckParameters
    public let shape: HeadstockShape
    /// Things worth knowing that do not stop the build.
    public private(set) var warnings: [String] = []

    let t: Double            // board thickness on the centre line
    let x1: Double, x12: Double
    public let xEnd: Double  // nut end of the board
    public let xBreak: Double  // where the headstock face starts stepping down (nut end plus any straight)

    /// A pocket cut from the top: a rectangle in plan, `depth` below the top surface.
    public struct Pocket: Sendable {
        public var name: String
        public var x0: Double, x1: Double, y0: Double, y1: Double
        public var depth: Double
        /// Cut right through the neck (no floor).
        public var through = false
        func covers(_ q: P) -> Bool { q.x > x0 && q.x < x1 && q.y > y0 && q.y < y1 }
    }
    public private(set) var pockets: [Pocket] = []

    /// The strings, as laid out for the markers: an in-line headstock's posts are set from them.
    public let strings: StringSpacing

    public init(board: FretboardLayout, neck: NeckParameters, shape: HeadstockShape, strings: StringSpacing = StringSpacing()) {
        self.board = board
        self.p = neck
        t = board.params.thickness
        x1 = board.fretX(1)
        x12 = board.fretX(min(12, board.params.fretCount))
        xEnd = board.xEnd
        xBreak = board.xEnd + neck.nutLedge(fenderNut: board.params.fenderNut)
        self.strings = strings
        var s = neck.headstockMirrored ? shape.mirrored() : shape
        if s.inlineTuners { s.holes = Self.posts(s.holes, board: board, strings: strings) }
        self.shape = s
        pockets = makePockets()
    }

    // MARK: Tuner posts

    /// In-line posts set so each string runs straight on from the board through the nut and touches its post's
    /// inner side (the side facing away from the tuner edge), as it does when wound on. `drawn` gives how far
    /// along each post is (u, from the nut end of the board); the post nearest the nut takes the string nearest
    /// the tuner edge. Returns post centres in the same (u, v) frame.
    static func posts(_ drawn: [P], board L: FretboardLayout, strings: StringSpacing) -> [P] {
        let n = min(drawn.count, strings.gauges.count)
        guard n > 0 else { return drawn }
        let along = drawn.sorted { $0.x < $1.x }
        let side: Double = along[0].y >= 0 ? 1 : -1
        let scale = L.params.scaleLength
        // Strings by their place at the nut, outermost on the tuner side first.
        let order = (1...strings.gauges.count).sorted {
            side * strings.y(string: $0, fromNut: 0, layout: L) > side * strings.y(string: $1, fromNut: 0, layout: L)
        }
        let r = HeadstockShape.tunerHoleDiameter / 2
        var out = along
        for i in 0..<n {
            let k = order[i]
            let y0 = strings.y(string: k, fromNut: 0, layout: L)
            let slope = -(strings.y(string: k, fromNut: scale, layout: L) - y0) / scale   // dy/dx toward the headstock
            let x = L.xEnd + along[i].x
            let q = P(x, y0 + slope * (x - L.xNut))
            var nrm = simd_normalize(P(-slope, 1))
            if nrm.y * side < 0 { nrm = -nrm }
            let c = q + nrm * (r + strings.gauges[k - 1] * Units.mmPerInch / 2)
            out[i] = P(c.x - L.xEnd, c.y)
        }
        return out
    }

    // MARK: Small helpers

    static func smooth(_ u: Double) -> Double { let c = min(1, max(0, u)); return c * c * (3 - 2 * c) }

    // MARK: Surfaces

    /// Height of the neck's top: the gluing face, then the headstock face.
    public func topZ(_ x: Double, _ y: Double) -> Double {
        -Self.stepDown(x - xBreak, drop: p.headstockDrop, radius: p.headstockDropRadius)
    }

    /// Depth of the flat headstock's back below the gluing face: its thickness under the stepped-down face.
    var flatBackDepth: Double { p.headstockThickness + max(0, p.headstockDrop) }
    /// Where the flat headstock's back starts curving down from the carve (toward the 1st fret from the nut).
    var flatBackStart: Double { xEnd - max(1, xEnd - x1) * p.headstockBackBlend / 100 }

    /// Flat headstock: a cove. Between where the curve starts (toward the 1st fret) and the nut, every line along the
    /// neck curves down from the carve to the headstock's back on a parabola: tangent to the carve where it starts,
    /// getting steeper all the way, so the transition is concave everywhere (no bulge, no crease) and the neck only
    /// gets deeper. At the nut the back is the headstock's flat back, which carries on under the stepped-down face.
    func flatDepth(_ x: Double, _ y: Double, neck: Double) -> Double {
        let back = flatBackDepth, start = flatBackStart
        guard x > start else { return neck }
        guard x < xEnd else { return back }
        // The section where the cove starts, stretched to the board's width here (which narrows a touch toward
        // the nut), so the back only ever gets deeper.
        let ys = y * carveHalfWidth(start) / max(1, carveHalfWidth(x))
        let n0 = max(neck, carveDepth(start, ys))
        let u = (x - start) / max(1e-6, xEnd - start)
        return n0 + max(0, back - n0) * u * u
    }

    /// Fender-style step down, `s` past where it starts: a circular arc that leaves the neck face at an angle and
    /// meets the headstock face tangentially, `drop` lower.
    static func stepDown(_ s: Double, drop d: Double, radius: Double) -> Double {
        guard d > 0, s > 0 else { return 0 }
        let r = max(radius, d)
        let len = (r * r - (r - d) * (r - d)).squareRoot()
        guard s < len else { return d }
        return d - r + (r * r - (len - s) * (len - s)).squareRoot()
    }

    /// Half-width of the neck's carve at x (the board's outline, continued past the nut end).
    func carveHalfWidth(_ x: Double) -> Double {
        x <= xEnd ? max(1, board.outlineHalfWidth(at: x)) : board.taperHalfWidth(at: x)
    }

    /// Value at x of something given at the 1st and 12th frets, carried on in a straight line.
    func along(_ a: Double, _ b: Double, _ x: Double) -> Double {
        guard abs(x12 - x1) > 1e-6 else { return a }
        return a + (b - a) * (x - x1) / (x12 - x1)
    }

    static func superellipse(_ y: Double, hw: Double, depth: Double, n: Double, shoulder s: Double) -> Double {
        let r = abs(y) / hw
        guard r < 1 else { return s }
        return s + (depth - s) * pow(max(0, 1 - pow(r, n)), 1 / n)
    }

    /// Depth of the carved back below the gluing face, before the heel and headstock.
    /// `centre` and `edge` replace the depth at the middle and at the shoulders; `lean` scales the asymmetry.
    func carveDepth(_ x: Double, _ y: Double, centre: Double? = nil, edge: Double? = nil, lean: Double = 1) -> Double {
        let hw = carveHalfWidth(x)
        let s = edge ?? max(0.5, p.shoulder)
        let d = (centre ?? carveCentre(x)) + lean * p.asymmetry / 2 * max(-1, min(1, y / hw))
        if p.profile == .gm4 {
            // GM4 sections: 18 mm past the nut and 375 mm back from it; in between, and beyond, as the loft.
            let f = max(0, min(1, (xEnd - x - 18) / (375 - 18)))
            let k = 0.8315 + (0.6610 - 0.8315) * f, m = 0.8667 + (0.9375 - 0.8667) * f
            let g = max(-1, min(1, p.gm4Fullness))
            // Fullness moves the curve's pole: toward the corner (fuller) or toward the straight line (a V).
            let k2 = g >= 0 ? k + g * (1 - k) * 0.6 : k + g * (k - 0.5)
            let m2 = g >= 0 ? m + g * (1 - m) * 0.8 : m + g * (m - 0.5)
            return Self.bezier(y, hw: hw, depth: d, shoulder: s, across: k2, down: m2)
        }
        if p.profile == .curves, !p.carveStations.isEmpty {
            let r = abs(y) / hw
            guard r < 1 else { return s }
            return s + (d - s) * curveFraction(x, r: r, bass: y > 0)
        }
        let n = max(1.2, min(5, along(p.shapeFirstFret, p.shapeTwelfthFret, x)))
        return Self.superellipse(y, hw: hw, depth: d, n: n, shoulder: s)
    }

    /// X of a fret, fractional frets allowed.
    func fretX(_ f: Double) -> Double {
        board.xNut - (board.params.scaleLength - board.params.scaleLength / pow(2, f / 12))
    }

    /// Curves carve: the depth fraction (1 centre line, 0 shoulder) at r of the half-width, blended between the
    /// stations either side of x, held beyond the first and last; then the fullness applied.
    func curveFraction(_ x: Double, r: Double, bass: Bool) -> Double {
        let st = p.carveStations.sorted { $0.fret < $1.fret }
        func at(_ s: CarveStation) -> Double { CarveStation.value(bass ? s.bass : s.treble, at: r) }
        var f: Double
        // x falls toward the heel as the fret number rises.
        if st.count == 1 || x >= fretX(st[0].fret) { f = at(st[0]) }
        else if x <= fretX(st[st.count - 1].fret) { f = at(st[st.count - 1]) }
        else {
            var i = 0
            while i < st.count - 2 && x < fretX(st[i + 1].fret) { i += 1 }
            let xa = fretX(st[i].fret), xb = fretX(st[i + 1].fret)
            let u = abs(xa - xb) < 1e-6 ? 0 : (xa - x) / (xa - xb)
            f = at(st[i]) + (at(st[i + 1]) - at(st[i])) * u
        }
        let g = max(-1, min(1, p.carveFullness))
        guard abs(g) > 1e-9, f > 0 else { return f }
        // Fullness bends the curve toward its ends: + raises the middle (fuller), - drops it (slimmer).
        return f <= 1 ? pow(f, pow(2, -1.5 * g)) : f
    }

    /// Quadratic Bézier half-section from the centre (0, depth) to the shoulder (hw, s), its middle pole at
    /// `across` of the half-width and `down` of the way from the shoulder to the centre depth.
    static func bezier(_ y: Double, hw: Double, depth: Double, shoulder s: Double, across k: Double, down m: Double) -> Double {
        let r = abs(y) / hw
        guard r < 1 else { return s }
        // x(t)/hw = 2k t + (1 - 2k) t^2, rising for k < 1.
        let a = 1 - 2 * k
        let u = abs(a) < 1e-9 ? r / (2 * k) : (-2 * k + (4 * k * k + 4 * a * r).squareRoot()) / (2 * a)
        let pole = s + m * (depth - s)
        return (1 - u) * (1 - u) * depth + 2 * u * (1 - u) * pole + u * u * s
    }

    /// The carve's depth on the centreline, before any asymmetry.
    func carveCentre(_ x: Double) -> Double { max(max(0.5, p.shoulder) + 2, along(p.depthFirstFret, p.depthTwelfthFret, x) - t) }

    /// Where the flat heel ends, from the heel end of the board: halfway between the fret before the body join
    /// and the join fret (the 15th and 16th by default). Nothing is carved behind it, so the heel can be shaped by
    /// hand to suit the body.
    public static func heelFlatEnd(board: FretboardLayout, neck: NeckParameters) -> Double {
        let f = max(2, neck.bodyJoinFret)
        return max(0, (board.fretX(f - 1) + board.fretX(f)) / 2)
    }

    var heelFlatEnd: Double { Self.heelFlatEnd(board: board, neck: p) }

    /// Depth of the full heel's cross-section.
    /// Flat bottom right across, so the bottom edges are sharp and straight.
    func heelDepth(_ x: Double, _ y: Double) -> Double { p.heelDepth - t }

    /// Depth of the back below z = 0 (positive).
    public func depth(_ x: Double, _ y: Double) -> Double {
        let carve = carveDepth(x, y)
        // Heel: flat at full depth up to heelFlatEnd, then an S-curve into the carve over heelTransition.
        let ht = (x - heelFlatEnd) / max(1, p.heelTransition)
        let w = 1 - Self.smooth(ht)
        let neck = carve + max(0, heelDepth(x, y) - carve) * w
        // Headstock.
        return flatDepth(x, y, neck: neck)
    }

    public func bottomZ(_ x: Double, _ y: Double) -> Double { -depth(x, y) }

    // MARK: Pockets

    var xNut: Double { board.xNut }

    func makePockets() -> [Pocket] {
        var out: [Pocket] = []
        let rw = p.trussRodWidth / 2
        switch p.trussRod {
        case .none: break
        case .spokeWheel:
            // Wheel at the heel; the rod's flared adjuster end sits next to it, the plain rod runs on toward the nut.
            let len = p.trussRodStart(notch: board.notchDepth)
            // Never narrower than the board's cutout; wider when the wheel needs it (hidden under the board).
            let ww = max(board.notchHalfWidth, (p.wheelDiameter + 1) / 2)
            let rod = p.rodLength(scale: board.params.scaleLength)
            let aw = max(p.adjusterWidth, p.trussRodWidth) / 2
            // Recess under the board's cutout: the same depth into the end and the same width.
            if len > 0 {
                out.append(Pocket(name: "spoke wheel", x0: 0, x1: len, y0: -ww, y1: ww, depth: p.wheelDepth,
                                  through: p.wheelDepth >= p.heelDepth - t - 1e-9))
            }
            out.append(Pocket(name: "truss rod adjuster", x0: len, x1: len + p.adjusterLength, y0: -aw, y1: aw,
                              depth: max(p.adjusterDepth, p.trussRodDepth)))
            out.append(Pocket(name: "truss rod", x0: len + p.adjusterLength, x1: min(len + rod, xNut - 5), y0: -rw, y1: rw,
                              depth: p.trussRodDepth))
        case .headstockAccess:
            // Adjuster at the headstock end: flared end under the access slot, the rod runs back toward the heel.
            let xa = xNut - 10
            let rod = p.rodLength(scale: board.params.scaleLength)
            let aw = max(p.adjusterWidth, p.trussRodWidth) / 2
            let xf = xa - p.adjusterLength
            out.append(Pocket(name: "truss rod", x0: max(5, xa - rod), x1: xf, y0: -rw, y1: rw, depth: p.trussRodDepth))
            out.append(Pocket(name: "truss rod adjuster", x0: xf, x1: xa, y0: -aw, y1: aw, depth: max(p.adjusterDepth, p.trussRodDepth)))
            let cw = max(p.accessWidth, p.trussRodWidth) / 2
            out.append(Pocket(name: "truss rod access", x0: xa, x1: xBreak + p.accessLength, y0: -cw, y1: cw, depth: p.trussRodDepth))
        }
        if p.carbonSlots > 0 {
            let x0 = p.carbonEndGap, x1 = xNut - p.carbonEndGap
            let cw = p.carbonWidth / 2
            let ys = p.carbonSlots == 1 ? [0.0] : [-p.carbonSpacing / 2, p.carbonSpacing / 2]
            for (i, yc) in ys.enumerated() {
                out.append(Pocket(name: "carbon slot \(i + 1)", x0: x0, x1: x1, y0: yc - cw, y1: yc + cw, depth: p.carbonDepth))
            }
        }
        return out.filter { $0.x1 > $0.x0 + 1 }
    }

    // MARK: Outline

    /// Shaft stations from the heel end to the nut end, close together round the heel corners.
    func shaftStations(step: Double) -> [Double] {
        var xs: [Double] = []
        let r = board.cornerRadius, tx = board.cornerTangentX
        if r > 0, tx > 0 {
            let phiT = acos(max(-1, min(1, 1 - tx / r)))
            let n = max(4, Int(ceil(phiT * r / (step / 2))))
            xs += (0..<n).map { r * (1 - cos(phiT * Double($0) / Double(n))) }
            xs += Outline.line(P(tx, 0), P(xEnd, 0), step: step).map(\.x)
        } else {
            xs += Outline.line(P(0, 0), P(xEnd, 0), step: step).map(\.x)
        }
        xs.append(xEnd)
        return xs
    }

    public enum BuildError: Error, CustomStringConvertible {
        case problems([String])
        case headstock(String)
        public var description: String {
            switch self {
            case .problems(let p): p.joined(separator: "\n")
            case .headstock(let s): s
            }
        }
    }

    /// The solid: the neck body, and the strip of cut features down its middle.
    public mutating func solid(step: Double = 2) throws -> LayeredSolid {
        var probs = p.problems(board: board.params)
        if carveDepth(xEnd, 0) > flatBackDepth + 1e-6 {
            probs.append(String(format: "The headstock's back (%.1f mm: thickness plus face drop) must be at least as deep as the neck at the nut (%.1f mm).",
                                flatBackDepth, carveDepth(xEnd, 0)))
        }
        if !probs.isEmpty { throw BuildError.problems(probs) }
        warnings = []

        guard let chainUV = shape.chain() else {
            throw BuildError.headstock("The headstock shape “\(shape.name)” does not reach the nut end.")
        }
        // Wood round each tuner hole: none is an error (the hole breaks the edge), under 3 mm a warning.
        for (i, h) in shape.holes.enumerated() where h.x > 0 {
            let inside = Geometry2D.contains(shape.outline, h)
            let wall = Geometry2D.ringDistance(shape.outline, h) - HeadstockShape.tunerHoleDiameter / 2
            if !inside || wall < 0.5 {
                throw BuildError.headstock(String(format: "Tuner hole %d breaks the edge of the headstock (%.1f mm of wood): the strings are too far out for this shape.", i + 1, inside ? wall : -wall))
            } else if wall < 3 {
                warnings.append(String(format: "Tuner hole %d has only %.1f mm of wood to the headstock edge.", i + 1, wall))
            }
        }
        let chain = chainUV.map { P(xEnd + $0.x, $0.y) }
        let hwEnd = board.taperHalfWidth(at: xEnd)
        if let f = chainUV.first, let l = chainUV.last, abs(f.y + hwEnd) > 0.5 || abs(l.y - hwEnd) > 0.5 {
            warnings.append(String(format: "The headstock shape is %.1f mm wide where it meets the neck; the neck is %.1f mm.", l.y - f.y, 2 * hwEnd))
        }

        // The strip of features: a grid of cells over every pocket edge.
        var strip: (xs: [Double], ys: [Double])? = nil
        if !pockets.isEmpty {
            let yMax = pockets.map { max(abs($0.y0), abs($0.y1)) }.max()! + 2
            var xs = Set([0.0]), ys = Set([-yMax, yMax])
            for k in pockets { xs.formUnion([max(0, k.x0), k.x1]); ys.formUnion([k.y0, k.y1]) }
            let sx = xs.sorted(), sy = ys.sorted()
            let xMax = sx.last!
            // The strip must stay inside the neck.
            let tooWide = stride(from: 0.0, through: min(xMax, xEnd), by: 2).contains { carveHalfWidth($0) < yMax + 1 }
            if tooWide { throw BuildError.problems(["The truss rod and carbon slots are too wide for the neck."]) }
            strip = (sx, sy)
        }

        var S = LayeredSolid()
        let top: (Double, Double) -> Double = { [self] x, y in topZ(x, y) }
        let bottom: (Double, Double) -> Double = { [self] x, y in bottomZ(x, y) }

        // Neck body: slabs along the shaft (beside the strip where it runs), then the headstock.
        let ym = strip?.ys.last ?? 0, xm = strip?.xs.last ?? 0
        var xs = shaftStations(step: step)
        // A slab must not run past the end of the strip, or the strip's notch would leave a hole there.
        var mustCut = -1
        if strip != nil, xm > 1e-6, xm < xEnd - 1e-6 {
            xs = xs.filter { abs($0 - xm) > 0.2 }
            let k = xs.firstIndex { $0 > xm }!
            xs.insert(xm, at: k)
            mustCut = k
        }
        var cuts = [0]
        for (i, x) in xs.enumerated().dropFirst() where x - xs[cuts.last!] >= 20 || i == xs.count - 1 || i == mustCut {
            if i == xs.count - 1, i - cuts.last! < 2, cuts.count > 1, cuts.last! != mustCut { cuts.removeLast() }
            cuts.append(i)
        }
        func hw(_ x: Double) -> Double { board.outlineHalfWidth(at: x) }
        // Across the shaft: ordered rows, the points closing up toward the edges where the carve turns down fast.
        func across(_ x: Double, from yIn: Double, to yOut: Double, count n: Int) -> [P] {
            (0...n).map { P(x, yIn + (yOut - yIn) * sin(Double($0) / Double(n) * .pi / 2)) }
        }
        for k in 0..<(cuts.count - 1) {
            let run = Array(xs[cuts[k]...cuts[k + 1]])
            let xa = run.first!
            let wMax = run.map(hw).max()!
            if strip != nil, xa < xm - 1e-9 {
                // Beside the strip (the strip runs at least to the end of a slab it starts in).
                let n = max(6, Int(ceil((wMax - ym) * .pi / 2 / step)) + 2)
                let lo = run.map { x in across(x, from: -ym, to: -hw(x), count: n).reversed() as [P] }
                let hi = run.map { x in across(x, from: ym, to: hw(x), count: n) }
                S.addGrid("neck", rows: lo, top: top, bottom: bottom)
                S.addGrid("neck", rows: hi, top: top, bottom: bottom)
            } else {
                let n = max(6, Int(ceil(wMax * .pi / 2 / step)) + 2)
                let rows = run.map { x -> [P] in Array(across(x, from: 0, to: -hw(x), count: n).reversed()) + Array(across(x, from: 0, to: hw(x), count: n).dropFirst()) }
                S.addGrid("neck", rows: rows, top: top, bottom: bottom)
            }
        }
        // Headstock: from the nut end of the board, round the strip if it runs on.
        var head = [P(xEnd, -hwEnd)] + chain + [P(xEnd, hwEnd)]
        if strip != nil, xm > xEnd + 1e-9 { head += [P(xEnd, ym), P(xm, ym), P(xm, -ym), P(xEnd, -ym)] }
        let outer = Outline.path(head + [head[0]], step: step)
        var holes: [[P]] = []
        let r = HeadstockShape.tunerHoleDiameter / 2
        for h in shape.holes where h.x > 0 {
            holes.append(Outline.arc(P(xEnd + h.x, h.y), r, 0, -2 * .pi, step: 0.8))
        }
        S.add("headstock", outer: outer, holes: holes, top: top, bottom: bottom)

        if let st = strip {
            for i in 0..<(st.xs.count - 1) {
                for j in 0..<(st.ys.count - 1) {
                    let xa = st.xs[i], xb = st.xs[i + 1], ya = st.ys[j], yb = st.ys[j + 1]
                    let c = P((xa + xb) / 2, (ya + yb) / 2)
                    let over = pockets.filter { $0.covers(c) }
                    if over.contains(where: \.through) { continue }
                    let d = over.map(\.depth).max() ?? 0
                    let cell = Outline.path([P(xa, ya), P(xb, ya), P(xb, yb), P(xa, yb), P(xa, ya)], step: step)
                    if d > 0 {
                        S.add("pocket", outer: cell, top: { [self] x, y in max(topZ(x, y) - d, bottomZ(x, y) + 0.3) }, bottom: bottom)
                    } else {
                        S.add("neck", outer: cell, top: top, bottom: bottom)
                    }
                }
            }
            // Wood left under each pocket.
            for k in pockets where !k.through && k.name != "spoke wheel" {
                var least = Double.infinity
                for x in stride(from: k.x0, through: k.x1, by: 2) {
                    for y in [k.y0, (k.y0 + k.y1) / 2, k.y1] { least = min(least, topZ(x, y) - k.depth - bottomZ(x, y)) }
                }
                if least < 2 { warnings.append(String(format: "Only %.1f mm of wood under the %@.", max(0, least), k.name)) }
            }
        }

        return S
    }

    public mutating func mesh(maxEdge: Double = 2) throws -> IndexedMesh {
        let s = try solid(step: maxEdge)
        let m = try s.mesh(maxEdge: maxEdge)
        guard m.isWatertight else { throw LayeredSolid.Failure.notWatertight }
        return m
    }
}
