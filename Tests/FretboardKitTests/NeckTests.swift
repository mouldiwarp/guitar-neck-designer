import Testing
import Foundation
import simd
@testable import FretboardKit

private func shapes(_ board: FretboardLayout, _ n: NeckParameters) -> [HeadstockShape] {
    HeadstockLibrary.builtins(a: board.taperHalfWidth(at: board.xEnd), ledge: n.nutLedge)
}

/// Holes through the solid, from its Euler characteristic (one closed surface).
func genus(_ m: IndexedMesh) -> Int {
    var e = Set<UInt64>()
    for t in m.triangles { for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { e.insert(IndexedMesh.key(min(a, b), max(a, b))) } }
    let v = Set(m.triangles.flatMap { [$0.x, $0.y, $0.z] }).count
    return (2 - (v - e.count + m.triangles.count)) / 2
}

private func save(_ m: IndexedMesh, _ name: String) throws {
    guard let dir = ProcessInfo.processInfo.environment["NECK_STL_OUT"] else { return }
    try STLWriter.binary(m).write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".stl"))
}

/// Flat and angled headstocks, with every shape, build a closed, sensible solid.
@Test(arguments: [false, true])
func neckBuildsWatertight(angled: Bool) throws {
    let board = FretboardLayout(FretboardParameters())
    var n = NeckParameters()
    n.headstockAngled = angled
    n.carbonSlots = 2
    let kind = angled ? "angled" : "flat"
    for s in shapes(board, n) {
        n.headstock = s.id
        var model = NeckModel(board: board, neck: n, shape: s)
        let t0 = Date()
        let m = try model.mesh()
        print(kind, s.id, "triangles", m.triangles.count, "time", Date().timeIntervalSince(t0), "warnings", model.warnings)
        #expect(m.isWatertight, "\(kind) \(s.id)")
        // The only holes through the neck are the tuner holes (none in an angled headstock).
        #expect(genus(m) == (angled ? 0 : s.holes.count), "\(kind) \(s.id) genus \(genus(m))")
        #expect(m.volume > 100_000 && m.volume < 600_000, "\(kind) \(s.id) volume \(m.volume)")
        try save(m, "neck-\(kind)-\(s.id)")
    }
    try save(MeshBuilder.build(board), "board")
}

/// The carve has the asked-for depth at the 1st and 12th frets (with the board) on the centre line.
@Test func neckCarveDepthMatchesSettings() {
    let board = FretboardLayout(FretboardParameters())
    let n = NeckParameters()
    let model = NeckModel(board: board, neck: n, shape: shapes(board, n)[0])
    let t = board.params.thickness
    #expect(abs(model.depth(board.fretX(1), 0) + t - n.depthFirstFret) < 0.01)
    #expect(abs(model.depth(board.fretX(12), 0) + t - n.depthTwelfthFret) < 0.01)
    // Bolt-on heel: full depth at the end.
    #expect(abs(model.depth(2, 0) + t - n.heelDepth) < 0.01)
}

/// The headstock is the set thickness (14.5 mm by default), flat or at any angle; flat ignores the angle.
@Test(arguments: [(false, 13.0), (true, 7.0), (true, 13.0), (true, 17.0)])
func headstockThickness(angled: Bool, angle: Double) {
    let board = FretboardLayout(FretboardParameters())
    var n = NeckParameters()
    #expect(n.headstockThickness == 14.5)
    n.headstockAngled = angled
    n.headstockAngle = angle
    let model = NeckModel(board: board, neck: n, shape: shapes(board, n)[0])
    let x = model.xBreak + 120
    let th = (model.topZ(x, 30) - model.bottomZ(x, 30)) * cos((angled ? angle : 0) * .pi / 180)
    #expect(abs(th - n.headstockThickness) < 0.05, "angled \(angled) \(angle)° thickness \(th)")
    // The face drops away behind the nut by the angle, or stays flat.
    let drop = model.topZ(model.xBreak + 100, 0) - model.topZ(model.xBreak + 50, 0)
    #expect(abs(drop + (angled ? 50 * tan(angle * .pi / 180) : 0)) < 0.05, "drop \(drop)")
}

/// An angled headstock gets a 4 mm, 2 mm-deep mark at each tuner centre: blind (no hole through), centred where the
/// tuner holes go along the face, and removing about a 4 mm cylinder 2 mm deep each.
@Test func angledHeadstockTunerMarks() throws {
    let board = FretboardLayout(FretboardParameters())
    var n = NeckParameters()
    n.headstockAngled = true
    n.headstock = "builtin.threeAndThree"
    let s = shapes(board, n).first { $0.id == n.headstock }!
    var marked = NeckModel(board: board, neck: n, shape: s)
    let m = try marked.mesh()
    #expect(m.isWatertight)
    #expect(genus(m) == 0)
    #expect(marked.marks.count == s.holes.count)
    // Centres: along the face from the nut, so foreshortened in plan by the angle.
    let cosA = cos(n.headstockAngle * .pi / 180)
    for (c, h) in zip(marked.marks, s.holes) {
        #expect(abs(c.x - (board.xEnd + n.nutLedge + (h.center.x - n.nutLedge) * cosA)) < 1e-6)
        #expect(abs(c.y - h.center.y) < 1e-6)
    }
    var none = n
    none.tunerMarkDepth = 0
    var plain = NeckModel(board: board, neck: none, shape: s)
    let removed = try plain.mesh().volume - m.volume
    let each = Double.pi * 2 * 2 * 2
    #expect(abs(removed - Double(s.holes.count) * each) < 0.03 * Double(s.holes.count) * each, "removed \(removed)")
    try save(m, "neck-angled-marks")
}

/// The flat headstock steps down like the Pedro Bexiga FreeCAD neck: the face leaves the neck face at the nut end of
/// the board on a 39 mm arc and runs into the headstock face 9 mm lower, tangentially, about 24.9 mm on.
@Test func flatHeadstockStepsDownOnAnArc() throws {
    let board = FretboardLayout(FretboardParameters())
    let n = NeckParameters()
    #expect(n.headstockDrop == 9 && n.headstockDropRadius == 39)
    let model = NeckModel(board: board, neck: n, shape: shapes(board, n)[0])
    let x0 = board.xEnd, len = (39.0 * 39 - 30 * 30).squareRoot()
    #expect(model.topZ(x0 - 1, 0) == 0)
    #expect(abs(model.topZ(x0 + len, 0) + 9) < 1e-9)
    #expect(model.topZ(x0 + 100, 0) == -9)
    // The FreeCAD STL's face, every 2 mm from 0.5 mm past where the step starts (x = 485.5 there), within 0.1 mm.
    let measured = [-0.4, -1.9, -3.2, -4.4, -5.4, -6.2, -7.0, -7.6, -8.1, -8.5, -8.7, -8.9, -9.0]
    for (i, z) in measured.enumerated() {
        let s = 0.5 + 2 * Double(i)
        #expect(abs(model.topZ(x0 + s, 0) - z) < 0.1, "\(s): \(model.topZ(x0 + s, 0))")
    }
    // Wood under the face everywhere in the step: across the whole headstock outline, not just the middle.
    for s in stride(from: 0.0, through: 60, by: 1) {
        for y in stride(from: -45.0, through: 45, by: 1) {
            #expect(model.topZ(x0 + s, y) - model.bottomZ(x0 + s, y) >= 0.5 - 1e-9)
        }
    }
    // Full thickness under the headstock face.
    #expect(abs(model.topZ(x0 + 120, 20) - model.bottomZ(x0 + 120, 20) - n.headstockThickness) < 0.05)
}

/// Flat headstock: the back curves down between the 1st fret and the nut, done by halfway, so the neck is never
/// thinner going from the 1st fret into the headstock than the headstock itself, and never waists in between.
@Test(arguments: [0.0, 9.0], [(50.0, NeckParameters.CarveProfile.round), (100.0, .round), (50.0, .gm4), (100.0, .gm4)])
func flatHeadstockNeverThins(drop: Double, blendProfile: (Double, NeckParameters.CarveProfile)) throws {
    let (blend, profile) = blendProfile
    let board = FretboardLayout(FretboardParameters())
    var n = NeckParameters(); n.headstockDrop = drop; n.headstockBackBlend = blend; n.profile = profile
    let model = NeckModel(board: board, neck: n, shape: shapes(board, n)[0])
    let x1 = board.fretX(1), xEnd = board.xEnd
    let start = xEnd - (xEnd - x1) * blend / 100
    func thick(_ x: Double, _ y: Double) -> Double { model.topZ(x, y) - model.bottomZ(x, y) }
    // Untouched carve on the 1st-fret side of the curve.
    #expect(abs(model.bottomZ(start - 0.5, 0) + model.carveDepth(start - 0.5, 0)) < 1e-6)
    // Across the curve and the step: never thinner than the headstock, and only getting deeper up to the nut.
    // (Measured at the same share of the width, as the board itself narrows a little toward the nut.)
    func across(_ x: Double, _ f: Double) -> Double { f * model.carveHalfWidth(min(x, xEnd)) }
    for f in [0.0, 0.45, -0.45, 0.8] {
        var last = thick(start, across(start, f))
        for x in stride(from: start, through: xEnd + 60, by: 0.5) {
            let t = thick(x, across(x, f))
            #expect(t >= min(last, n.headstockThickness) - 1e-6 || x > xEnd, "x \(x) f \(f): \(t)")
            #expect(t >= min(thick(start, across(start, f)), n.headstockThickness) - 1e-6, "x \(x) f \(f): \(t)")
            if x <= xEnd { #expect(t >= last - 1e-6, "thins at x \(x) f \(f)"); last = t }
        }
    }
    // No wall under the board's edge: right up to the nut, the back meets the edge at the shoulder.
    for x in stride(from: start, through: xEnd - 0.5, by: 0.5) {
        let e = model.carveHalfWidth(x) - 0.05
        // (A full C is steep at its edge anyway: about a tenth of its depth 0.05 mm in. The old wall was a third.)
        #expect(model.depth(x, e) < max(0.5, n.shoulder) + 0.12 * model.depth(x, 0), "wall under the board at x \(x): \(model.depth(x, e))")
    }
    // At the nut the middle of the back is already the headstock's back...
    #expect(abs(model.bottomZ(xEnd - 0.01, 0) + n.headstockThickness + drop) < 0.01)
    // ...but the section is still rounded, not squared off: near the edges it is far shallower than the middle.
    let hw = model.carveHalfWidth(xEnd)
    #expect(model.depth(xEnd - 0.01, hw - 1) < 0.5 * model.depth(xEnd - 0.01, 0))
    #expect(model.depth(xEnd - 0.01, hw * 0.7) < model.depth(xEnd - 0.01, 0) - 2)
    // Past the nut there is always wood under the stepped face, out to the edges of the headstock.
    for x in stride(from: xEnd, through: xEnd + 60, by: 0.5) {
        for y in stride(from: -45.0, through: 45, by: 1.5) {
            #expect(model.topZ(x, y) - model.bottomZ(x, y) >= max(0.5, n.shoulder) - 1e-6, "x \(x) y \(y)")
        }
    }
    #expect(abs(model.bottomZ(xEnd + 80, 5) + n.headstockThickness + drop) < 1e-6)
}

@Suite struct GM4Tests {
    /// The GM4 carve against the GM4 FreeCAD model's sections (depth below the gluing face, mm), with that
    /// model's depths and widths: centre 17.0 / 16.0 at the two loft stations, shoulder 1.
    @Test func carveMatchesFreeCAD() {
        // (half-width, centre depth, distance from nut, [(y, depth)])
        let heel: [(Double, Double)] = [(5, 16.38), (10, 15.16), (14, 13.41), (18, 11.20), (20, 9.38), (24, 5.49), (26, 2.92)]
        let head: [(Double, Double)] = [(14, 11.95), (20, 6.82), (22, 2.84)]
        for (y, want) in heel {
            let got = NeckModel.bezier(y, hw: 27.23, depth: 17.0, shoulder: 1, across: 0.6610, down: 0.9375)
            #expect(abs(got - want) < 0.25, "heel y=\(y): \(got) vs \(want)")
        }
        for (y, want) in head {
            let got = NeckModel.bezier(y, hw: 22.68, depth: 16.0, shoulder: 1, across: 0.8315, down: 0.8667)
            #expect(abs(got - want) < 0.35, "head y=\(y): \(got) vs \(want)")
        }
    }

    /// The GM4 carve with the GM4 headstock builds a closed solid.
    @Test func gm4NeckBuilds() throws {
        let board = FretboardLayout(FretboardParameters())
        var n = NeckParameters(); n.profile = .gm4; n.headstock = "builtin.gm4"
        let (m, w) = try NeckModel.build(board: board, neck: n)
        #expect(m.isWatertight && genus(m) == 6, "\(w)")
        try save(m, "neck-gm4-carve")
    }

    @Test func headstocksFaceTheRightWay() throws {
        let board = FretboardLayout(FretboardParameters())
        let shapes = HeadstockLibrary.all(board: board, neck: NeckParameters())
        let g = try #require(shapes.first { $0.id == "builtin.gm4" })
        let r = try #require(shapes.first { $0.id == "builtin.gm4Reverse" })
        // Low E tuner nearest the nut on the bass side; the reverse puts the high E there, on the treble side.
        #expect(g.holes.first!.center.y > 0 && r.holes.first!.center.y < 0)
        // Meets the neck's width at the nut end.
        let a = board.taperHalfWidth(at: board.xEnd)
        let chain = try #require(g.chain())
        #expect(abs(chain.first!.y.magnitude - a) < 0.05 && abs(chain.last!.y.magnitude - a) < 0.05)
    }
}
