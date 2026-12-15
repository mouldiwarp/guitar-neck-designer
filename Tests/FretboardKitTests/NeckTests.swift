import Testing
import Foundation
import simd
@testable import FretboardKit

private func shapes(_ board: FretboardLayout, _ n: NeckParameters) -> [HeadstockShape] {
    HeadstockLibrary.builtins(a: board.taperHalfWidth(at: board.xEnd), ledge: n.nutLedge(fenderNut: board.params.fenderNut))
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

/// Every headstock shape builds a closed, sensible solid.
@Test func neckBuildsWatertight() throws {
    let board = FretboardLayout(FretboardParameters())
    var n = NeckParameters()
    n.carbonSlots = 2
    let kind = "flat"
    for s in shapes(board, n) {
        n.headstock = s.id
        var model = NeckModel(board: board, neck: n, shape: s)
        let t0 = Date()
        let m = try model.mesh()
        print(kind, s.id, "triangles", m.triangles.count, "time", Date().timeIntervalSince(t0), "warnings", model.warnings)
        #expect(m.isWatertight, "\(kind) \(s.id)")
        // The only holes through the neck are the tuner holes.
        #expect(genus(m) == s.holes.count, "\(kind) \(s.id) genus \(genus(m))")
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

/// The heel is flat, square and full depth from the end to halfway between the 15th and 16th frets, for any
/// carve and scale; the carve only starts past it.
@Test(arguments: [(647.7, NeckParameters.CarveProfile.round), (628.65, .round), (647.7, .gm4)])
func heelFlatToHalfwayBetween15And16(scale: Double, profile: NeckParameters.CarveProfile) {
    var bp = FretboardParameters(); bp.scaleLength = scale
    let board = FretboardLayout(bp)
    var n = NeckParameters(); n.profile = profile
    let model = NeckModel(board: board, neck: n, shape: shapes(board, n)[0])
    let end = NeckModel.heelFlatEnd(board: board, neck: n)
    #expect(abs(end - (board.fretX(15) + board.fretX(16)) / 2) < 1e-9)
    #expect(end > board.fretX(16) && end < board.fretX(15))
    let full = n.heelDepth - bp.thickness
    var x = 0.0
    while x <= end {
        for y in stride(from: -25.0, through: 25.0, by: 2.5) where abs(y) < model.carveHalfWidth(x) - 0.5 {
            #expect(abs(model.depth(x, y) - full) < 1e-9, "x \(x) y \(y)")
        }
        x += end / 40
    }
    // Past it, the curve into the carve has begun.
    #expect(model.depth(end + n.heelTransition / 2, 0) < full - 0.5)
}

/// A different body join moves the end of the flat heel with it.
@Test func heelFollowsTheBodyJoinFret() {
    let board = FretboardLayout(FretboardParameters())
    var n = NeckParameters(); n.bodyJoinFret = 18
    let model = NeckModel(board: board, neck: n, shape: shapes(board, n)[0])
    let end = NeckModel.heelFlatEnd(board: board, neck: n)
    #expect(abs(end - (board.fretX(17) + board.fretX(18)) / 2) < 1e-9)
    #expect(abs(model.depth(end - 0.1, 0) - (n.heelDepth - board.params.thickness)) < 1e-9)
    n.bodyJoinFret = 40
    #expect(!n.problems(board: board.params).isEmpty)
}

/// The headstock is the set thickness (14.5 mm by default), its face flat past the step-down.
@Test func headstockThickness() {
    let board = FretboardLayout(FretboardParameters())
    let n = NeckParameters()
    #expect(n.headstockThickness == 14.5)
    let model = NeckModel(board: board, neck: n, shape: shapes(board, n)[0])
    let x = model.xBreak + 120
    let th = model.topZ(x, 30) - model.bottomZ(x, 30)
    #expect(abs(th - n.headstockThickness) < 0.05, "thickness \(th)")
    let drop = model.topZ(model.xBreak + 100, 0) - model.topZ(model.xBreak + 50, 0)
    #expect(abs(drop) < 0.05, "drop \(drop)")
}

/// The flat headstock steps down like the Pedro Bexiga FreeCAD neck: the face leaves the neck face at the nut end of
/// the board on a 39 mm arc and runs into the headstock face 9 mm lower, tangentially, about 24.9 mm on.
@Test func flatHeadstockStepsDownOnAnArc() throws {
    let board = FretboardLayout(FretboardParameters())
    let n = NeckParameters()
    #expect(n.headstockDrop == 9 && n.headstockDropRadius == 39)
    let model = NeckModel(board: board, neck: n, shape: shapes(board, n)[0])
    let x0 = model.xBreak, len = (39.0 * 39 - 30 * 30).squareRoot()
    #expect(abs(x0 - board.xEnd - 5) < 1e-9)  // a Les Paul style nut: 5 mm straight first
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

/// Flat headstock: the back coves down between the 1st fret and the nut, so the neck is never thinner going from
/// the 1st fret into the headstock than the headstock itself, never waists in between, and never bulges.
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
    // A cove: along the neck the back only ever bends one way (concave, never bulging), at the centre, part way
    // out and right at the board's edge.
    for f in [0.0, 0.5, -0.8, 0.99] {
        for x in stride(from: start + 0.5, through: xEnd - 0.5, by: 0.5) {
            let h = 0.25, y = across(x, f)
            let bend = model.depth(x + h, y) - 2 * model.depth(x, y) + model.depth(x - h, y)
            #expect(bend >= -1e-3, "bulges at x \(x) f \(f): \(bend)")
        }
    }
    // At the nut the back is the headstock's back, right across.
    for f in [0.0, 0.5, 0.95] {
        #expect(abs(model.bottomZ(xEnd - 0.01, across(xEnd, f)) + n.headstockThickness + drop) < 0.05)
    }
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

    /// The 3+3 from the CAD folder: 150.5 mm past the nut, 94 mm wide, symmetric, six 6 mm holes; builds closed.
    @Test func threePlusThreeFromCAD() throws {
        let board = FretboardLayout(FretboardParameters())
        var n0 = NeckParameters(); n0.nutLedgeOverride = 0  // measured from the board's end
        let s = try #require(HeadstockLibrary.all(board: board, neck: n0).first { $0.id == "builtin.threePlusThreeCAD" })
        let us = s.outline.map(\.x), vs = s.outline.map(\.y)
        #expect(abs(us.max()! - 150.5) < 0.05 && abs(vs.max()! - 47) < 0.05 && abs(vs.min()! + 47) < 0.05)
        #expect(s.holes.count == 6 && HeadstockShape.tunerHoleDiameter == 6)
        for h in s.holes { #expect(s.holes.contains { abs($0.x - h.x) < 0.02 && abs($0.y + h.y) < 0.02 }) }
        var n = NeckParameters(); n.headstock = s.id
        let (m, w) = try NeckModel.build(board: board, neck: n)
        #expect(m.isWatertight && genus(m) == 6, "\(w)")
        try save(m, "neck-flat-h33cad")
    }

    @Test func headstocksFaceTheRightWay() throws {
        let board = FretboardLayout(FretboardParameters())
        let shapes = HeadstockLibrary.all(board: board, neck: NeckParameters())
        let g = try #require(shapes.first { $0.id == "builtin.gm4" })
        let r = try #require(shapes.first { $0.id == "builtin.gm4Reverse" })
        // Low E tuner nearest the nut on the bass side; the reverse puts the high E there, on the treble side.
        #expect(g.holes.first!.y > 0 && r.holes.first!.y < 0)
        // Meets the neck's width at the nut end.
        let a = board.taperHalfWidth(at: board.xEnd)
        let chain = try #require(g.chain())
        #expect(abs(chain.first!.y.magnitude - a) < 0.05 && abs(chain.last!.y.magnitude - a) < 0.05)
    }
}

@Suite struct TrussRodTests {
    private func model(scale: Double, _ edit: (inout NeckParameters) -> Void = { _ in }) -> NeckModel {
        var b = FretboardParameters(); b.scaleLength = scale
        let board = FretboardLayout(b)
        var n = NeckParameters(); edit(&n)
        return NeckModel(board: board, neck: n, shape: shapes(board, n)[0])
    }

    /// 440 mm for 25.5", 420 mm for 24.75"; the flared adjuster end sits next to the spoke wheel, at the heel.
    @Test(arguments: [(647.7, 440.0), (628.65, 420.0)])
    func spokeWheelRodByScale(scale: Double, rod: Double) throws {
        let m = model(scale: scale)
        let wheel = try #require(m.pockets.first { $0.name == "spoke wheel" })
        let adj = try #require(m.pockets.first { $0.name == "truss rod adjuster" })
        let chan = try #require(m.pockets.first { $0.name == "truss rod" })
        #expect(wheel.x0 == 0 && adj.x0 == wheel.x1 && chan.x0 == adj.x1)
        // The recess matches the board's cutout depth; never narrower than the cutout, wide enough for the wheel.
        #expect(wheel.x1 == m.board.params.cutoutDepth && wheel.y1 - wheel.y0 == max(m.board.params.cutoutWidth, 21))
        #expect(abs(adj.x1 - adj.x0 - 60) < 1e-9 && abs(adj.y1 - adj.y0 - 9.25) < 1e-9 && adj.depth == 11.4)
        #expect(abs(chan.x1 - adj.x0 - rod) < 1e-9, "rod runs \(chan.x1 - adj.x0)")
        #expect(chan.depth == 9.5 && chan.x1 < m.xNut - 5)
        #expect(NeckParameters().problems(board: m.board.params).isEmpty)
    }

    /// Whatever the board's cutout is set to, the neck's recess follows it.
    @Test func recessFollowsTheBoardCutout() throws {
        var b = FretboardParameters(); b.cutoutDepth = 6; b.cutoutWidth = 22
        let board = FretboardLayout(b)
        let n = NeckParameters()
        let m = NeckModel(board: board, neck: n, shape: shapes(board, n)[0])
        let wheel = try #require(m.pockets.first { $0.name == "spoke wheel" })
        #expect(wheel.x1 == 6 && wheel.y0 == -11 && wheel.y1 == 11)
    }

    /// A 20 mm wheel fits the default 18 mm recess; a shallower one is reported. A bigger wheel widens the recess
    /// past the board's cutout (no error), and a recess the full depth of the heel cuts through cleanly.
    @Test func wheelMustFit() throws {
        let b = FretboardParameters()
        var n = NeckParameters()
        #expect(n.wheelDiameter == 20 && n.wheelDepthNeeded <= n.wheelDepth && n.problems(board: b).isEmpty)
        n.wheelDepth = 15
        #expect(n.problems(board: b).isEmpty && n.spokeWheelWarnings(board: b).contains { $0.contains("20 mm spoke wheel") })
        let (shallow, sw) = try NeckModel.build(board: FretboardLayout(b), neck: n)
        #expect(shallow.isWatertight && sw.contains { $0.contains("20 mm spoke wheel") })
        n.wheelDiameter = 25; n.wheelDepth = n.heelDepth - b.thickness
        #expect(n.problems(board: b).isEmpty, "\(n.problems(board: b))")
        let board = FretboardLayout(b)
        let m = NeckModel(board: board, neck: n, shape: shapes(board, n)[0])
        let wheel = try #require(m.pockets.first { $0.name == "spoke wheel" })
        #expect(wheel.through && wheel.y1 == 13)
        let (mesh, w) = try NeckModel.build(board: board, neck: n)
        #expect(mesh.isWatertight && !w.contains { $0.contains("spoke wheel") }, "\(w)")
        try save(mesh, "neck-wheel-through")
    }

    /// A set length overrides the scale; one too long for the neck is reported.
    @Test func rodTooLongIsReported() {
        var b = FretboardParameters(); b.scaleLength = 628.65
        var n = NeckParameters(); n.trussRodLength = 470
        #expect(n.problems(board: b).isEmpty && n.spokeWheelWarnings(board: b).contains { $0.contains("470 mm rod") })
    }

    /// Headstock adjust: the flared end is at the headstock end, under the access slot.
    @Test func headstockAdjusterAtTheHeadstock() throws {
        let m = model(scale: 647.7) { $0.trussRod = .headstockAccess }
        let adj = try #require(m.pockets.first { $0.name == "truss rod adjuster" })
        let chan = try #require(m.pockets.first { $0.name == "truss rod" })
        let acc = try #require(m.pockets.first { $0.name == "truss rod access" })
        #expect(chan.x1 == adj.x0 && adj.x1 == acc.x0 && abs(acc.x0 - chan.x0 - 440) < 1e-9)
    }
}

@Suite struct GM4FullnessTests {
    private func depth(_ g: Double, _ y: Double) -> Double {
        let board = FretboardLayout(FretboardParameters())
        var n = NeckParameters(); n.profile = .gm4; n.gm4Fullness = g
        let m = NeckModel(board: board, neck: n, shape: shapes(board, n)[0])
        return m.carveDepth(m.x12, y)
    }

    /// Same centre depth whatever the fullness; fuller adds wood toward the edges, slimmer takes it away.
    @Test func fullnessKeepsTheCentreAndMovesTheSides() {
        #expect(abs(depth(1, 0) - depth(0, 0)) < 1e-6 && abs(depth(-1, 0) - depth(0, 0)) < 1e-6)
        for y in [8.0, 14.0, 18.0] {
            #expect(depth(1, y) > depth(0.5, y) && depth(0.5, y) > depth(0, y) && depth(0, y) > depth(-1, y), "y=\(y)")
        }
    }

    /// Fullness out of range is reported; the full range builds closed solids.
    @Test(arguments: [-1.0, 1.0])
    func fullnessBuilds(g: Double) throws {
        let board = FretboardLayout(FretboardParameters())
        var n = NeckParameters(); n.profile = .gm4; n.gm4Fullness = g; n.headstock = "builtin.gm4"
        let (m, w) = try NeckModel.build(board: board, neck: n)
        #expect(m.isWatertight && genus(m) == 6, "\(w)")
        try save(m, "neck-gm4-full\(g > 0 ? "+" : "-")1")
        n.gm4Fullness = 1.5
        #expect(!n.problems(board: board.params).isEmpty)
    }
}

/// 6 in line, normal, reverse and mirrored, on two string layouts: every string runs straight on from the board
/// through the nut and just touches its 6 mm post on the post's inner side, the post nearest the nut taking the
/// string nearest the tuner edge; the neck still builds closed with all six holes.
@Test(arguments: ["builtin.gm4", "builtin.gm4Reverse"], [false, true])
func inlinePostsLineUpWithTheStrings(id: String, mirrored: Bool) throws {
    let board = FretboardLayout(FretboardParameters())
    var n = NeckParameters()
    n.headstock = id
    n.headstockMirrored = mirrored
    for wide in [false, true] {
        var st = StringSpacing()
        if wide { st.nutEdgeInset = 2.5; st.bridgeSpan = 54 }
        let shape = HeadstockLibrary.all(board: board, neck: n).first { $0.id == id }!
        let model = NeckModel(board: board, neck: n, shape: shape, strings: st)
        let posts = model.shape.holes
        #expect(posts.count == 6)
        let side: Double = posts[0].y > 0 ? 1 : -1
        let scale = board.params.scaleLength
        let atNut = (1...6).map { st.y(string: $0, fromNut: 0, layout: board) }
        let order = (1...6).sorted { side * atNut[$0 - 1] > side * atNut[$1 - 1] }
        for (i, k) in order.enumerated() {
            // The string line: through the nut and on toward the bridge.
            let a = SIMD2(board.xNut, atNut[k - 1])
            let b = SIMD2(board.xNut - scale, st.y(string: k, fromNut: scale, layout: board))
            let c = SIMD2(board.xEnd + posts[i].x, posts[i].y)
            let d = simd_normalize(b - a)
            let off = (c - a).x * d.y - (c - a).y * d.x   // signed distance from the line
            let want = 3 + st.gauges[k - 1] * 25.4 / 2
            #expect(abs(abs(off) - want) < 1e-6, "\(id) string \(k) off \(off)")
            // The post is on the tuner side of its string: the string wraps on its inner side.
            let yOnLine = a.y + (b.y - a.y) * (c.x - a.x) / (b.x - a.x)
            #expect((c.y - yOnLine) * side > 0)
        }
        var m = model
        let mesh = try m.mesh()
        #expect(mesh.isWatertight && genus(mesh) == 6, "\(id) \(m.warnings)")
        print(id, mirrored, wide, posts.map { String(format: "(%.2f, %.2f)", $0.x, $0.y) }, m.warnings)
        if !mirrored, !wide { try save(mesh, "neck-posts-\(id)") }
    }
}

/// Straight past the nut: 5 mm for a Les Paul style nut on the neck, none for a Fender nut in a slot, unless set.
@Test func nutLedgeFollowsTheNut() throws {
    var n = NeckParameters()
    #expect(n.nutLedge(fenderNut: false) == 5)
    #expect(n.nutLedge(fenderNut: true) == 0)
    n.nutLedgeOverride = 2
    #expect(n.nutLedge(fenderNut: false) == 2 && n.nutLedge(fenderNut: true) == 2)
    var p = FretboardParameters()
    p.fenderNut = false
    let gibson = NeckModel(board: FretboardLayout(p), neck: NeckParameters(), shape: shapes(FretboardLayout(p), NeckParameters())[0])
    p.fenderNut = true
    let fender = NeckModel(board: FretboardLayout(p), neck: NeckParameters(), shape: shapes(FretboardLayout(p), NeckParameters())[0])
    #expect(abs(gibson.xBreak - gibson.xEnd - 5) < 1e-9)
    #expect(abs(fender.xBreak - fender.xEnd) < 1e-9)
    // An old file's "nutLedge": 0 is ignored, so it gets the automatic value.
    var f = ProjectFile(); f.neck = NeckParameters()
    var j = try JSONSerialization.jsonObject(with: f.encoded()) as! [String: Any]
    var neck = j["neck"] as! [String: Any]; neck["nutLedge"] = 0.0; j["neck"] = neck
    let back = try ProjectFile.decode(JSONSerialization.data(withJSONObject: j))
    #expect(back.neck.nutLedgeOverride == nil)
}
