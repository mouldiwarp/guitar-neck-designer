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
    /// Plan positions of the tuner marks in an angled headstock (filled in by `solid`).
    public private(set) var marks: [P] = []

    let t: Double            // board thickness on the centre line
    let x1: Double, x12: Double
    public let xEnd: Double  // nut end of the board
    public let xBreak: Double  // where the headstock face leaves the neck plane
    let angled: Bool
    let tanA: Double, cosA: Double

    /// A pocket cut from the top: a rectangle in plan, `depth` below the top surface.
    public struct Pocket: Sendable {
        public var name: String
        public var x0: Double, x1: Double, y0: Double, y1: Double
        public var depth: Double
        func covers(_ q: P) -> Bool { q.x > x0 && q.x < x1 && q.y > y0 && q.y < y1 }
    }
    public private(set) var pockets: [Pocket] = []

    public init(board: FretboardLayout, neck: NeckParameters, shape: HeadstockShape) {
        self.board = board
        self.p = neck
        t = board.params.thickness
        x1 = board.fretX(1)
        x12 = board.fretX(min(12, board.params.fretCount))
        xEnd = board.xEnd
        xBreak = board.xEnd + neck.nutLedge
        angled = neck.headstockAngled
        let a = neck.headstockAngled ? neck.headstockAngle * .pi / 180 : 0
        tanA = tan(a); cosA = cos(a)
        let placed = shape.placed(offset: neck.headstockOffset, shift: neck.headstockShift,
                                  rotation: neck.headstockRotation, mirrored: neck.headstockMirrored)
        self.shape = placed
        pockets = makePockets()
    }

    // MARK: Small helpers

    static func smooth(_ u: Double) -> Double { let c = min(1, max(0, u)); return c * c * (3 - 2 * c) }
    /// Smooth maximum: rounds the crease where two surfaces meet, over about `k`.
    static func smax(_ a: Double, _ b: Double, _ k: Double) -> Double {
        guard k > 1e-9 else { return max(a, b) }
        let h = max(k - abs(a - b), 0) / k
        return max(a, b) + h * h * k / 4
    }
    /// 0 before -r, u after +r, a parabola between: a rounded hinge.
    static func hinge(_ u: Double, _ r: Double) -> Double {
        if u <= -r { return 0 }
        if u >= r { return u }
        return (u + r) * (u + r) / (4 * r)
    }

    // MARK: Surfaces

    /// Height of the neck's top: the gluing face, then the headstock face.
    public func topZ(_ x: Double, _ y: Double) -> Double {
        if angled { return -tanA * Self.hinge(x - xBreak, 6) }
        return -Self.stepDown(x - xBreak, drop: p.headstockDrop, radius: p.headstockDropRadius)
    }

    /// Depth of the flat headstock's back below the gluing face: its thickness under the stepped-down face.
    var flatBackDepth: Double { p.headstockThickness + max(0, p.headstockDrop) }
    /// Where the flat headstock's back starts curving down from the carve (toward the 1st fret from the nut).
    var flatBackStart: Double { xEnd - max(1, xEnd - x1) * p.headstockBackBlend / 100 }

    /// Flat headstock, a rounded transition that never thins:
    /// - from the curve's start to the nut the carve keeps its rounded section while its middle deepens smoothly to
    ///   the headstock's back (thickness plus face drop);
    /// - past the nut the shoulders rise with the stepped-down face, always keeping wood under it, and fill out to
    ///   the headstock's flat back once the face has finished stepping down.
    func flatDepth(_ x: Double, _ y: Double, neck: Double) -> Double {
        let back = flatBackDepth, start = flatBackStart
        guard x > start else { return neck }
        let s0 = max(0.5, p.shoulder)
        let c0 = carveCentre(start)
        let w = Self.smooth((x - start) / max(1e-6, xEnd - start))
        let centre = c0 + max(0, back - c0) * w
        // The section keeps its shape from where the curve starts (only its depth changes), stretched across to the
        // board's edge so the shoulder stays right under it (no wall under the board as the centre deepens).
        let ys = y * carveHalfWidth(start) / max(1, carveHalfWidth(min(x, xEnd)))
        if x <= xEnd { return carveDepth(start, ys, centre: centre) }
        let sd = -topZ(x, y)
        let sigma = Self.smooth((x - xEnd) / flatShoulderRun)
        let edge = min(back, sd + s0 + (p.headstockThickness - s0) * sigma)
        // The round back runs on into the headstock's flat back, the crease between them rounded off (more so as the
        // flat comes up to meet it), never a cliff.
        // Under the stepped face there is always at least as much wood as where the curve started.
        let round = max(carveDepth(start, ys, centre: centre, lean: 1 - sigma),
                        carveDepth(start, ys, centre: c0, lean: 1 - sigma) + sd)
        return min(back, Self.smax(round, edge, 8 * sigma))
    }

    /// How far past the nut the shoulders take to fill out to the flat back: to the end of the face's step down.
    var flatShoulderRun: Double {
        let d = max(0, p.headstockDrop), r = max(p.headstockDropRadius, d)
        return max(20, p.nutLedge + (r * r - (r - d) * (r - d)).squareRoot())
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
            return Self.bezier(y, hw: hw, depth: d, shoulder: s, across: 0.8315 + (0.6610 - 0.8315) * f,
                               down: 0.8667 + (0.9375 - 0.8667) * f)
        }
        let n = max(1.2, min(5, along(p.shapeFirstFret, p.shapeTwelfthFret, x)))
        return Self.superellipse(y, hw: hw, depth: d, n: n, shoulder: s)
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

    /// Depth of the full heel's cross-section.
    /// Flat bottom right across, so the bottom edges are sharp and straight.
    func heelDepth(_ x: Double, _ y: Double) -> Double { p.heelDepth - t }

    /// Depth of the back below z = 0 (positive).
    public func depth(_ x: Double, _ y: Double) -> Double {
        let carve = carveDepth(x, y)
        // Heel: full depth up to heelLength, an S-curve back to the carve over heelTransition.
        let ht = (x - p.heelLength) / max(1, p.heelTransition)
        let w = 1 - Self.smooth(ht)
        var neck = carve + max(0, heelDepth(x, y) - carve) * w
        // Headstock.
        let fadeStart = angled ? xBreak : xEnd
        let c = 1 - Self.smooth((x - fadeStart) / max(1, p.headstockTransition))
        let plate: Double, pw: Double
        if angled {
            if p.voluteHeight > 0 {
                let hw = carveHalfWidth(x), g = (x - (xBreak + 8)) / 18
                neck += p.voluteHeight * exp(-g * g) * max(0, 1 - (y / hw) * (y / hw))
            }
            plate = max(0, tanA * (x - xBreak) + p.headstockThickness / cosA)
            pw = min(1, plate / 4)
        } else {
            let pr = Self.smooth((x - xEnd) / max(1, 0.6 * p.headstockTransition))
            plate = (p.headstockThickness - topZ(x, y)) * pr
            pw = pr
        }
        if !angled { return flatDepth(x, y, neck: neck) }
        let k = 8 * min(1, 4 * min(c, pw))
        let d = Self.smax(neck * c, plate, k)
        // Never let the stepped-down face come through the back: keep at least the shoulder's wood under it.
        return angled ? d : max(d, -topZ(x, y) + max(0.5, p.shoulder))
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
            let notch = board.notchDepth
            let len = notch + p.wheelDiameter / 2 + 1
            let ww = (p.wheelDiameter + 1) / 2
            out.append(Pocket(name: "spoke wheel", x0: 0, x1: len, y0: -ww, y1: ww, depth: p.wheelDepth))
            out.append(Pocket(name: "truss rod", x0: len, x1: xNut - p.trussRodNutGap, y0: -rw, y1: rw, depth: p.trussRodDepth))
        case .headstockAccess:
            let xa = xNut - 10
            out.append(Pocket(name: "truss rod", x0: 20, x1: xa, y0: -rw, y1: rw, depth: p.trussRodDepth))
            let aw = max(p.accessWidth, p.trussRodWidth) / 2
            out.append(Pocket(name: "truss rod access", x0: xa, x1: xBreak + p.accessLength, y0: -aw, y1: aw, depth: p.trussRodDepth))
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

    /// Plan x of a point on the headstock face (an angled face is foreshortened in plan).
    func planX(_ u: Double) -> Double {
        let ledge = p.nutLedge
        return xEnd + (u <= ledge || !angled ? u : ledge + (u - ledge) * cosA)
    }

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
        if !p.headstockAngled, carveDepth(xEnd, 0) > flatBackDepth + 1e-6 {
            probs.append(String(format: "The headstock's back (%.1f mm: thickness plus face drop) must be at least as deep as the neck at the nut (%.1f mm).",
                                flatBackDepth, carveDepth(xEnd, 0)))
        }
        if !probs.isEmpty { throw BuildError.problems(probs) }
        warnings = []
        marks = []

        guard let chainUV = shape.chain() else {
            throw BuildError.headstock("The headstock shape “\(shape.name)” does not reach the nut end: move it back.")
        }
        let chain = chainUV.map { P(planX($0.x), $0.y) }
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
        if !angled {
            for h in shape.holes where h.center.x > 0 {
                let d = h.diameter ?? p.tunerHoleDiameter
                let c = P(planX(h.center.x), h.center.y)
                holes.append(Outline.arc(c, d / 2, 0, -2 * .pi, step: 1.2))
            }
        } else if p.tunerMarkDepth > 0 {
            // Marks: a flat-bottomed hole the marking bit cuts straight down, its centre where the drill point goes.
            for h in shape.holes where h.center.x > 0 {
                let c = P(planX(h.center.x), h.center.y)
                let ring = Outline.arc(c, p.tunerMarkDiameter / 2, 0, 2 * .pi, step: 0.4)
                holes.append(ring.reversed())
                let floor = topZ(c.x, c.y) - p.tunerMarkDepth
                marks.append(c)
                S.add("tuner mark", outer: ring + [ring[0]], top: { _, _ in floor }, bottom: bottom)
            }
        } else if !shape.holes.isEmpty {
            warnings.append("Tuner holes are not marked (mark depth is 0): drill them square to the headstock face.")
        }
        S.add("headstock", outer: outer, holes: holes, top: top, bottom: bottom)

        if let st = strip {
            for i in 0..<(st.xs.count - 1) {
                for j in 0..<(st.ys.count - 1) {
                    let xa = st.xs[i], xb = st.xs[i + 1], ya = st.ys[j], yb = st.ys[j + 1]
                    let c = P((xa + xb) / 2, (ya + yb) / 2)
                    let d = pockets.filter { $0.covers(c) }.map(\.depth).max() ?? 0
                    let cell = Outline.path([P(xa, ya), P(xb, ya), P(xb, yb), P(xa, yb), P(xa, ya)], step: step)
                    if d > 0 {
                        S.add("pocket", outer: cell, top: { [self] x, y in max(topZ(x, y) - d, bottomZ(x, y) + 0.3) }, bottom: bottom)
                    } else {
                        S.add("neck", outer: cell, top: top, bottom: bottom)
                    }
                }
            }
            // Wood left under each pocket.
            for k in pockets {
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
