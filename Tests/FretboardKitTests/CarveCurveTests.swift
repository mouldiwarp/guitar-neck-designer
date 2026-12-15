import Testing
import Foundation
import simd
@testable import FretboardKit

private func gm4(_ board: FretboardLayout, _ n: NeckParameters) -> HeadstockShape {
    HeadstockLibrary.builtins(a: board.taperHalfWidth(at: board.xEnd), ledge: n.nutLedge(fenderNut: board.params.fenderNut))[0]
}

private func saveSTL(_ m: IndexedMesh, _ name: String) throws {
    guard let dir = ProcessInfo.processInfo.environment["NECK_STL_OUT"] else { return }
    try STLWriter.binary(m).write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".stl"))
}

/// The curve family and its smooth interpolation through the samples.
@Test func carveCurveSamplesAndInterpolates() {
    let c = CarveStation.curve(back: 2, shoulders: 2)   // a circle-like C: sqrt(1 - r^2)
    for r in stride(from: 0.0, through: 0.97, by: 0.01) {
        #expect(abs(CarveStation.value(c, at: r) - (1 - r * r).squareRoot()) < 0.02, "r \(r)")
    }
    #expect(CarveStation.value(c, at: 0) == 1)
    #expect(abs(CarveStation.value(c, at: 1)) < 1e-9)
    // Monotone: never rises toward the edge.
    let v = CarveStation.curve(back: 1.35, shoulders: 1.8)
    var last = 2.0
    for r in stride(from: 0.0, through: 1.0, by: 0.005) {
        let f = CarveStation.value(v, at: r)
        #expect(f <= last + 1e-9); last = f
    }
}

/// Every template sets a buildable neck at its depths; ones too thin for the default truss rod say so.
@Test func templatesBuildAtTheirDepths() throws {
    let board = FretboardLayout(FretboardParameters())
    let t = board.params.thickness
    #expect(CarveTemplate.library.count >= 15)
    #expect(Set(CarveTemplate.library.map(\.id)).count == CarveTemplate.library.count)
    for tpl in CarveTemplate.library {
        var n = NeckParameters()
        tpl.apply(to: &n, boardThickness: t)
        let d = tpl.depths(boardThickness: t)
        let probs = n.problems(board: board.params)
        if !probs.isEmpty {
            // Only the shallow necks (Ibanez) object, and only to the default 9.5 mm rod.
            #expect(probs.allSatisfy { $0.contains("truss rod channel") }, "\(tpl.id) \(probs)")
            n.trussRodDepth = 6; n.adjusterDepth = 7.5
            if d.first - t < 11 { n.trussRod = .none }
        }
        #expect(n.problems(board: board.params).isEmpty, "\(tpl.id)")
        let model = NeckModel(board: board, neck: n, shape: gm4(board, n))
        #expect(abs(model.section(fret: 1).depthWithBoard - d.first) < 0.01, "\(tpl.id)")
        #expect(abs(model.section(fret: 12).depthWithBoard - d.twelfth) < 0.01, "\(tpl.id)")
    }
}

/// A few templates as meshes, for Sculta.
@Test(arguments: ["fender.50ssoftv", "gibson.asymmetricalslimtaper", "fender.51ufat", "fender.modernd"])
func templateMeshes(id: String) throws {
    let board = FretboardLayout(FretboardParameters())
    var n = NeckParameters()
    try #require(CarveTemplate.library.first { $0.id == id }).apply(to: &n)
    n.carbonSlots = 2
    let (m, w) = try NeckModel.build(board: board, neck: n)
    #expect(m.isWatertight, "\(id)")
    #expect(genus(m) == 6, "\(id)")
    print(id, "volume", m.volume, w)
    try saveSTL(m, "neck-tpl-\(id)")
}

/// The asymmetric template is deeper on the bass side and fuller there.
@Test func asymmetricTemplateLeansToBass() throws {
    let board = FretboardLayout(FretboardParameters())
    var n = NeckParameters()
    try #require(CarveTemplate.library.first { $0.id == "gibson.asymmetricalslimtaper" }).apply(to: &n)
    let model = NeckModel(board: board, neck: n, shape: gm4(board, n))
    let x = board.fretX(5), hw = board.outlineHalfWidth(at: x)
    for r in [0.3, 0.6, 0.85] {
        #expect(model.depth(x, r * hw) > model.depth(x, -r * hw) + 0.1, "r \(r)")
    }
}

/// Fullness makes the curves carve fuller or slimmer, keeping the centre depth.
@Test func curvesFullness() throws {
    let board = FretboardLayout(FretboardParameters())
    var n = NeckParameters()
    try #require(CarveTemplate.library.first).apply(to: &n)
    let x = board.fretX(5), y = 0.7 * board.outlineHalfWidth(at: x)
    func d(_ g: Double) -> (Double, Double) {
        n.carveFullness = g
        let m = NeckModel(board: board, neck: n, shape: gm4(board, n))
        return (m.depth(x, 0), m.depth(x, y))
    }
    let (c0, s0) = d(0), (c1, s1) = d(0.7), (c2, s2) = d(-0.7)
    #expect(abs(c0 - c1) < 1e-9 && abs(c0 - c2) < 1e-9)
    #expect(s1 > s0 + 0.5 && s2 < s0 - 0.5)
}

/// Stations at several frets blend along the neck.
@Test func stationsBlendAlongTheNeck() {
    let board = FretboardLayout(FretboardParameters())
    var n = NeckParameters()
    n.profile = .curves
    let v = CarveStation.shape(fret: 1, back: 1.3, shoulders: 1.6), u = CarveStation.shape(fret: 12, back: 3, shoulders: 3)
    n.carveStations = [u, v]   // any order
    let m = NeckModel(board: board, neck: n, shape: gm4(board, n))
    let r = 0.6
    let f1 = m.curveFraction(board.fretX(1), r: r, bass: true), f12 = m.curveFraction(board.fretX(12), r: r, bass: true)
    let f6 = m.curveFraction(m.xOfFret(6.5), r: r, bass: true)
    #expect(abs(f1 - CarveStation.value(v.bass, at: r)) < 1e-9)
    #expect(abs(f12 - CarveStation.value(u.bass, at: r)) < 1e-9)
    #expect(f6 > f1 + 0.05 && f6 < f12 - 0.05)
    #expect(abs(m.curveFraction(board.fretX(0), r: r, bass: true) - f1) < 1e-9)   // held before the first
}

/// A drawing of a neck's section, fitted back, gives the curve it was drawn from.
@Test func traceRoundTripFromSection() throws {
    let board = FretboardLayout(FretboardParameters())
    var n = NeckParameters()
    try #require(CarveTemplate.library.first { $0.id == "gibson.asymmetricalslimtaper" }).apply(to: &n)
    n.asymmetry = 0
    n.trussRod = .none
    let model = NeckModel(board: board, neck: n, shape: gm4(board, n))
    let s = model.section(fret: 1, samples: 200)
    let fit = try ProfileTrace.fit([s.neck + [s.neck[0]]], fret: 1)
    #expect(fit.wholeSection)
    #expect(abs(fit.width - 2 * s.halfWidth) < 0.2)
    #expect(abs(fit.centreDepth - s.depthNeck) < 0.15)
    // Rebuilt from the fit, the back is where it was: within 0.15 mm over the curve (the last few percent
    // toward the shoulder rise near-vertically, so are checked across, not up and down).
    func rebuilt(_ f: [Double], _ r: Double) -> Double {
        fit.shoulderDepth + (fit.centreDepth - fit.shoulderDepth) * CarveStation.value(f, at: r)
    }
    for r in stride(from: 0.0, through: 0.95, by: 0.01) {
        #expect(abs(rebuilt(fit.station.bass, r) - model.depth(s.x, r * s.halfWidth)) < 0.15, "bass r \(r)")
        #expect(abs(rebuilt(fit.station.treble, r) - model.depth(s.x, -r * s.halfWidth)) < 0.15, "treble r \(r)")
    }
    // Mirrored drawing, bass on the left.
    let flipped = try ProfileTrace.fit([s.neck.map { SIMD2(-$0.x, $0.y) }], fret: 1, bassOnRight: false)
    for i in 0..<CarveStation.grid.count { #expect(abs(flipped.station.bass[i] - fit.station.bass[i]) < 0.03) }
}

/// The same from a picture: the section filled in black on white, with a speck of dirt to ignore.
@Test func traceFromRasterImage() throws {
    let board = FretboardLayout(FretboardParameters())
    var n = NeckParameters()
    try #require(CarveTemplate.library.first { $0.id == "fender.50ssoftv" }).apply(to: &n)
    let model = NeckModel(board: board, neck: n, shape: gm4(board, n))
    let s = model.section(fret: 1)
    let px = 12.0   // pixels per mm
    let w = Int(2 * s.halfWidth * px) + 40, h = Int(s.depthNeck * px) + 40
    var mask = [Bool](repeating: false, count: w * h)
    for row in 0..<h { for col in 0..<w {
        let y = (Double(col) - 20) / px - s.halfWidth, z = -(Double(row) - 20) / px
        if abs(y) <= s.halfWidth, z <= 0, z >= -model.depth(s.x, y) { mask[row * w + col] = true }
    } }
    for row in 2..<6 { for col in 2..<6 { mask[row * w + col] = true } }   // dirt
    let pts = ProfileTrace.points(mask: mask, width: w, height: h)
    let fit = try ProfileTrace.fit([pts], fret: 1)
    #expect(abs(fit.width / px - 2 * s.halfWidth) < 0.3)
    #expect(abs(fit.centreDepth / px - s.depthNeck) < 0.3)
    for r in stride(from: 0.0, through: 0.95, by: 0.01) {
        let d = (fit.shoulderDepth + (fit.centreDepth - fit.shoulderDepth) * CarveStation.value(fit.station.bass, at: r)) / px
        #expect(abs(d - model.depth(s.x, r * s.halfWidth)) < 0.3, "r \(r)")
    }
}

/// SVG paths (with curves, relative moves and mm units), DXF polylines and CSV points are read.
@Test func traceFileFormats() throws {
    let svg = """
    <svg xmlns="http://www.w3.org/2000/svg" width="86mm" height="40mm" viewBox="0 0 43 20">
      <path d="M 0 0 L 43 0 L 43 1 C 43 25, 0 25, 0 1 Z" stroke="black"/>
    </svg>
    """
    let (lines, mm) = ProfileTrace.parseSVG(svg)
    #expect(abs(mm - 2) < 1e-9)
    let all = lines.flatMap { $0 }
    #expect(abs((all.map(\.x).max()! - all.map(\.x).min()!) - 43) < 1e-9)
    #expect(all.map(\.y).max()! == 0 && all.map(\.y).min()! < -18)   // flipped: the back is below
    let fit = try ProfileTrace.fit(lines, fret: 1)
    #expect(fit.wholeSection && abs(fit.centreDepth - 19) < 0.3)

    let dxf = ["0", "SECTION", "2", "ENTITIES", "0", "LWPOLYLINE", "8", "0", "90", "3", "70", "0",
               "10", "-21", "20", "0", "10", "0", "20", "-20", "10", "21", "20", "0", "0", "ENDSEC", "0", "EOF"].joined(separator: "\n")
    let dl = ProfileTrace.parseDXF(dxf)
    #expect(dl.count == 1 && dl[0].count == 3 && dl[0][1] == SIMD2(0, -20))
    let csv = "y,z\n-21,0\n-10,-17\n0,-20\n10,-17\n21,0\n"
    let cl = ProfileTrace.parseCSV(csv)
    #expect(cl.count == 1 && cl[0].count == 5)
    let cf = try ProfileTrace.fit(cl, fret: 5)
    #expect(!cf.wholeSection && abs(cf.width - 42) < 1e-9 && abs(cf.centreDepth - 20) < 0.3)
}

/// Depths measured at several frets give the 1st and 12th fret depths on a straight line.
@Test func depthsFromSeveralFrets() {
    let x: (Double) -> Double = { 600 - 648 * (1 - pow(2, -$0 / 12)) }
    let d = ProfileTrace.depths(at: [(1, 21), (5, 21.8), (12, 23.2)], x: x, currentTaper: 2)
    #expect(abs(d.first - 21) < 0.15 && abs(d.twelfth - 23.2) < 0.15)
    let one = ProfileTrace.depths(at: [(5, 22)], x: x, currentTaper: 2)
    #expect(abs(one.twelfth - one.first - 2) < 1e-9 && one.first < 22 && one.twelfth > 22)
}

/// The GM-Guitars GM4 template is the built-in GM4 carve: same depths and, section by section, the same back.
@Test func gm4TemplateMatchesBuiltIn() throws {
    let board = FretboardLayout(FretboardParameters())
    var old = NeckParameters(); old.profile = .gm4
    let g = NeckParameters.gm4Depths, t = board.params.thickness
    old.depthFirstFret = t + g.first; old.depthTwelfthFret = t + g.twelfth
    var new = old
    try #require(CarveTemplate.library.first { $0.id == "gmguitars.gm4" }).apply(to: &new, boardThickness: t)
    #expect(abs(new.depthFirstFret - old.depthFirstFret) < 0.01 && abs(new.depthTwelfthFret - old.depthTwelfthFret) < 0.01)
    let a = NeckModel(board: board, neck: old, shape: gm4(board, old))
    let b = NeckModel(board: board, neck: new, shape: gm4(board, new))
    var worst = 0.0
    for fret in stride(from: 1.0, through: 20, by: 0.5) {
        let x = a.xOfFret(fret), hw = a.carveHalfWidth(x)
        for r in stride(from: -0.98, through: 0.98, by: 0.02) {
            worst = max(worst, abs(a.carveDepth(x, r * hw) - b.carveDepth(x, r * hw)))
        }
    }
    #expect(worst < 0.15, "worst \(worst) mm")
    print("GM4 template vs built-in, worst", worst)
    let (m, _) = try NeckModel.build(board: board, neck: new)
    #expect(m.isWatertight && genus(m) == 6)
    try saveSTL(m, "neck-tpl-gm4")
}
