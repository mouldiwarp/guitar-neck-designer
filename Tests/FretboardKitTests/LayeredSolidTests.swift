import Testing
import Foundation
import simd
@testable import FretboardKit

/// A block with a pocket, a lower step and a thinner tail: every kind of wall the mesher makes.
@Test func layeredSolidIsWatertightWithTheRightVolume() throws {
    typealias P = SIMD2<Double>
    let s = 2.0
    func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [P] {
        Outline.path([P(x0, y0), P(x1, y0), P(x1, y1), P(x0, y1), P(x0, y0)], step: s)
    }
    var L = LayeredSolid()
    let pocket = rect(20, -3, 80, 3)
    L.add("block", outer: rect(0, -15, 100, 15), holes: [pocket.reversed()], top: { _, _ in 0 }, bottom: { _, _ in -20 })
    L.add("pocket", outer: pocket, top: { _, _ in -10 }, bottom: { _, _ in -20 })
    L.add("step", outer: rect(100, -15, 150, 15), top: { _, _ in -5 }, bottom: { _, _ in -20 })
    L.add("tail", outer: rect(150, -15, 170, 15), top: { _, _ in -5 }, bottom: { _, _ in -10 })
    let m = try L.mesh(maxEdge: 3)
    #expect(m.isWatertight)
    let block: Double = 100 * 30 * 20 - 60 * 6 * 10
    let expected: Double = block + 50 * 30 * 15 + 20 * 30 * 5
    #expect(abs(m.volume - expected) < 1e-6 * expected, "volume \(m.volume) vs \(expected)")
    if let dir = ProcessInfo.processInfo.environment["NECK_STL_OUT"] {
        try STLWriter.binary(m).write(to: URL(fileURLWithPath: dir).appendingPathComponent("layered.stl"))
    }
}

/// Curved top and bottom: the volume converges on the integral.
@Test func layeredSolidFollowsCurvedFaces() throws {
    typealias P = SIMD2<Double>
    var L = LayeredSolid()
    let outer = Outline.path([P(0, -10), P(50, -10), P(50, 10), P(0, 10), P(0, -10)], step: 1)
    L.add("arch", outer: outer, top: { _, y in 5 - 0.02 * y * y }, bottom: { _, _ in 0 })
    let m = try L.mesh(maxEdge: 1)
    #expect(m.isWatertight)
    // Integral of 5 - 0.02 y^2 over y in [-10, 10] is 100 - 0.02 * 2000 / 3; times 50.
    let expected: Double = 50 * (100 - 0.02 * 2000 / 3)
    #expect(abs(m.volume - expected) < 0.01 * expected, "volume \(m.volume) vs \(expected)")
}
