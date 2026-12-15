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

/// Every joint, truss rod and headstock shape builds a closed, sensible solid.
@Test(arguments: [NeckParameters.Joint.boltOn, .setNeck])
func neckBuildsWatertight(joint: NeckParameters.Joint) throws {
    let board = FretboardLayout(FretboardParameters())
    var n = NeckParameters.preset(joint)
    n.carbonSlots = 2
    for s in shapes(board, n) {
        n.headstock = s.id
        var model = NeckModel(board: board, neck: n, shape: s)
        let t0 = Date()
        let m = try model.mesh()
        print(joint, s.id, "triangles", m.triangles.count, "time", Date().timeIntervalSince(t0), "warnings", model.warnings)
        #expect(m.isWatertight, "\(joint) \(s.id)")
        // The only holes through the neck are the tuner holes (none in an angled headstock).
        #expect(genus(m) == (n.headstockAngle > 0 ? 0 : s.holes.count), "\(joint) \(s.id) genus \(genus(m))")
        #expect(m.volume > 100_000 && m.volume < 600_000, "\(joint) \(s.id) volume \(m.volume)")
        try save(m, "neck-\(joint.rawValue)-\(s.id)")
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

/// The headstock is the set thickness, flat or angled.
@Test func headstockThickness() {
    let board = FretboardLayout(FretboardParameters())
    for joint in NeckParameters.Joint.allCases {
        let n = NeckParameters.preset(joint)
        let model = NeckModel(board: board, neck: n, shape: shapes(board, n)[0])
        let x = model.xBreak + 120
        let th = (model.topZ(x, 30) - model.bottomZ(x, 30)) * cos(n.headstockAngle * .pi / 180)
        #expect(abs(th - n.headstockThickness) < 0.05, "\(joint) thickness \(th)")
    }
}
