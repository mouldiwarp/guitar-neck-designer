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
