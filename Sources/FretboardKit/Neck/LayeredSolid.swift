import Foundation
import simd

/// A closed solid made of plan regions, each with its own top and bottom height: the shape a two-sided CNC job
/// makes. Every region is a polygon (outer ring counter-clockwise, holes clockwise) whose points come from one
/// shared pool, so neighbouring regions share their edges exactly. Where neighbours' tops or bottoms differ, a
/// vertical wall joins them; on the outside, a wall joins a region's own top and bottom. The result is watertight
/// by construction.
public struct LayeredSolid {
    public typealias P = SIMD2<Double>

    public struct Region {
        /// Point ids: the outer ring first (counter-clockwise), then holes (clockwise).
        public var rings: [[Int]]
        public var top: (Double, Double) -> Double
        public var bottom: (Double, Double) -> Double
        public var name: String
        public init(name: String, rings: [[Int]], top: @escaping (Double, Double) -> Double, bottom: @escaping (Double, Double) -> Double) {
            self.name = name; self.rings = rings; self.top = top; self.bottom = bottom
        }
    }

    public private(set) var points: [P] = []
    private var index: [SIMD2<Int64>: Int] = [:]
    public var regions: [Region] = []

    public init() {}

    /// The id of a point, shared with any earlier point within 0.1 micron.
    public mutating func id(_ p: P) -> Int {
        let k = SIMD2<Int64>(Int64((p.x * 1e4).rounded()), Int64((p.y * 1e4).rounded()))
        if let i = index[k] { return i }
        points.append(p)
        index[k] = points.count - 1
        return points.count - 1
    }

    /// Ids of a ring, dropping repeats (consecutive, and a closing copy of the first point).
    public mutating func ring(_ pts: [P]) -> [Int] {
        var out: [Int] = []
        for p in pts {
            let i = id(p)
            if out.last != i { out.append(i) }
        }
        if out.count > 1, out.first == out.last { out.removeLast() }
        return out
    }

    public mutating func add(_ name: String, outer: [P], holes: [[P]] = [], top: @escaping (Double, Double) -> Double, bottom: @escaping (Double, Double) -> Double) {
        let o = ring(outer)
        let h = holes.map { ring($0) }.filter { $0.count >= 3 }
        regions.append(Region(name: name, rings: [o] + h, top: top, bottom: bottom))
    }

    // MARK: Meshing

    public enum Failure: Error, CustomStringConvertible {
        case badRegion(String)
        case notWatertight
        public var description: String {
            switch self {
            case .badRegion(let n): "The \(n) outline could not be meshed (it may cross itself)."
            case .notWatertight: "The model has a gap (it is not watertight)."
            }
        }
    }

    /// Meshes the solid. Interior edges of every face are split until no longer than `maxEdge`; region boundaries
    /// are used as given, so densify them beforehand.
    public func mesh(maxEdge: Double) throws -> IndexedMesh {
        var pts = points
        let regions = Self.resolveJunctions(regions, points)
        var w = Welder()
        var tris: [SIMD3<Int32>] = []
        // Vertex ids of each region's top and bottom, by point id.
        var topV = [[Int: Int32]](repeating: [:], count: regions.count)
        var botV = [[Int: Int32]](repeating: [:], count: regions.count)
        // Every vertex at each boundary point, for splitting walls where several levels meet.
        var levels: [Int: Set<Int32>] = [:]

        func tv(_ r: Int, _ i: Int) -> Int32 {
            if let v = topV[r][i] { return v }
            let p = pts[i]
            let v = w.index(SIMD3(p.x, p.y, regions[r].top(p.x, p.y)))
            topV[r][i] = v
            return v
        }
        func bv(_ r: Int, _ i: Int) -> Int32 {
            if let v = botV[r][i] { return v }
            let p = pts[i]
            let v = w.index(SIMD3(p.x, p.y, regions[r].bottom(p.x, p.y)))
            botV[r][i] = v
            return v
        }

        // Faces.
        for (r, reg) in regions.enumerated() {
            guard let outer = reg.rings.first, outer.count >= 3 else { throw Failure.badRegion(reg.name) }
            let holes = Array(reg.rings.dropFirst())
            let tri = Geometry2D.triangulate(outer: outer.map { pts[$0] }, holes: holes.map { $0.map { pts[$0] } })
            let ids = outer + holes.flatMap { $0 }
            var t = tri.map { SIMD3(Int32(ids[Int($0.x)]), Int32(ids[Int($0.y)]), Int32(ids[Int($0.z)])) }
                .filter { $0.x != $0.y && $0.y != $0.z && $0.z != $0.x }
            guard !t.isEmpty else { throw Failure.badRegion(reg.name) }
            Self.refine(&t, &pts, maxLen: maxEdge)
            Self.flip(&t, pts)
            for f in t {
                tris.append(SIMD3(tv(r, Int(f.x)), tv(r, Int(f.y)), tv(r, Int(f.z))))
                tris.append(SIMD3(bv(r, Int(f.x)), bv(r, Int(f.z)), bv(r, Int(f.y))))
            }
        }

        // Directed boundary edges and their owners.
        var owner: [SIMD2<Int>: Int] = [:]
        for (r, reg) in regions.enumerated() {
            for ring in reg.rings {
                for k in 0..<ring.count { owner[SIMD2(ring[k], ring[(k + 1) % ring.count])] = r }
            }
        }
        for (r, reg) in regions.enumerated() {
            for ring in reg.rings {
                for i in ring {
                    levels[i, default: []].insert(tv(r, i))
                    levels[i, default: []].insert(bv(r, i))
                }
            }
        }
        func z(_ v: Int32) -> Double { w.vertices[Int(v)].z }

        /// The wall under edge a→b (region on the left, the lower side on the right), split at every level between.
        func wall(_ a: Int, _ b: Int, upper: (Int32, Int32), lower: (Int32, Int32)) {
            func side(_ i: Int, _ u: Int32, _ l: Int32) -> [Int32] {
                let zu = z(u), zl = z(l)
                guard zu > zl + 1e-9 else { return [u] }
                let mid = (levels[i] ?? []).filter { z($0) < zu - 1e-9 && z($0) > zl + 1e-9 }.sorted { z($0) > z($1) }
                return [u] + mid + [l]
            }
            let A = side(a, upper.0, lower.0), B = side(b, upper.1, lower.1)
            var i = 0, j = 0
            while i < A.count - 1 || j < B.count - 1 {
                let advanceA = j >= B.count - 1 || (i < A.count - 1 && z(A[i + 1]) >= z(B[j + 1]))
                if advanceA {
                    tris.append(SIMD3(A[i], A[i + 1], B[j])); i += 1
                } else {
                    tris.append(SIMD3(A[i], B[j + 1], B[j])); j += 1
                }
            }
        }

        for (r, reg) in regions.enumerated() {
            for ring in reg.rings {
                for k in 0..<ring.count {
                    let a = ring[k], b = ring[(k + 1) % ring.count]
                    let ta = tv(r, a), tb = tv(r, b)
                    let n = owner[SIMD2(b, a)]
                    guard let n else {
                        wall(a, b, upper: (ta, tb), lower: (bv(r, a), bv(r, b)))
                        continue
                    }
                    // Step in the top: the higher side makes the wall.
                    let na = tv(n, a), nb = tv(n, b)
                    if z(ta) + z(tb) > z(na) + z(nb) + 1e-9 { wall(a, b, upper: (ta, tb), lower: (na, nb)) }
                    // Step in the bottom: the deeper side makes the wall.
                    let ba = bv(r, a), bb = bv(r, b), ma = bv(n, a), mb = bv(n, b)
                    if z(ba) + z(bb) < z(ma) + z(mb) - 1e-9 { wall(a, b, upper: (ma, mb), lower: (ba, bb)) }
                }
            }
        }

        var m = IndexedMesh()
        m.vertices = w.vertices
        m.triangles = tris.filter { $0.x != $0.y && $0.y != $0.z && $0.z != $0.x }
        return m
    }

    /// Adds to every ring edge the points of other rings that lie on it, so regions built separately share their
    /// edges point for point (a T-junction would leave a crack).
    static func resolveJunctions(_ regions: [Region], _ pts: [P]) -> [Region] {
        let cell = 4.0
        func key(_ p: P) -> SIMD2<Int> { SIMD2(Int(floor(p.x / cell)), Int(floor(p.y / cell))) }
        var used = Set<Int>()
        for r in regions { for ring in r.rings { used.formUnion(ring) } }
        var grid: [SIMD2<Int>: [Int]] = [:]
        for i in used { grid[key(pts[i]), default: []].append(i) }
        let tol = 1e-5
        return regions.map { reg in
            var r = reg
            r.rings = reg.rings.map { ring in
                var out: [Int] = []
                for k in 0..<ring.count {
                    let a = ring[k], b = ring[(k + 1) % ring.count]
                    out.append(a)
                    let pa = pts[a], pb = pts[b], d = pb - pa
                    let len2 = simd_length_squared(d)
                    guard len2 > 0 else { continue }
                    let lo = key(simd_min(pa, pb) - tol), hi = key(simd_max(pa, pb) + tol)
                    var on: [(Double, Int)] = []
                    for gx in lo.x...hi.x {
                        for gy in lo.y...hi.y {
                            for i in grid[SIMD2(gx, gy)] ?? [] where i != a && i != b {
                                let t = simd_dot(pts[i] - pa, d) / len2
                                guard t > 1e-9, t < 1 - 1e-9 else { continue }
                                if simd_distance(pa + t * d, pts[i]) < tol { on.append((t, i)) }
                            }
                        }
                    }
                    out += on.sorted { $0.0 < $1.0 }.map(\.1)
                }
                return out
            }
            return r
        }
    }

    /// Splits interior edges longer than `maxLen` in two (both triangles sharing them). Boundary edges are kept.
    static func refine(_ tris: inout [SIMD3<Int32>], _ pts: inout [P], maxLen: Double) {
        let max2 = maxLen * maxLen
        func key(_ p: P) -> SIMD2<Int64> { SIMD2(Int64((p.x * 1e4).rounded()), Int64((p.y * 1e4).rounded())) }
        var used = Set(pts.map(key))
        var skip = Set<UInt64>()
        for _ in 0..<80 {
            flip(&tris, pts)
            var map: [UInt64: Int] = [:]
            map.reserveCapacity(tris.count * 3)
            for (i, t) in tris.enumerated() {
                for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { map[IndexedMesh.key(a, b)] = i }
            }
            var cands: [(Double, Int32, Int32)] = []
            for t in tris {
                for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] where a < b && map[IndexedMesh.key(b, a)] != nil && !skip.contains(IndexedMesh.key(a, b)) {
                    let l = simd_distance_squared(pts[Int(a)], pts[Int(b)])
                    if l > max2 { cands.append((l, a, b)) }
                }
            }
            if cands.isEmpty { return }
            cands.sort { $0.0 > $1.0 }
            var touched = Set<Int>()
            for (_, a, b) in cands {
                guard let ti = map[IndexedMesh.key(a, b)], let tj = map[IndexedMesh.key(b, a)],
                      !touched.contains(ti), !touched.contains(tj) else { continue }
                let c = other(tris[ti], a, b), d = other(tris[tj], a, b)
                let mid = (pts[Int(a)] + pts[Int(b)]) / 2
                // A midpoint on an existing point (a collinear sliver) would weld onto it: leave that edge.
                guard used.insert(key(mid)).inserted else { skip.insert(IndexedMesh.key(a, b)); continue }
                touched.insert(ti); touched.insert(tj)
                pts.append(mid)
                let m = Int32(pts.count - 1)
                tris[ti] = SIMD3(a, m, c); tris.append(SIMD3(m, b, c))
                tris[tj] = SIMD3(b, m, d); tris.append(SIMD3(m, a, d))
            }
        }
    }

    /// Delaunay edge flips over the interior edges, so splitting long edges does not breed slivers.
    static func flip(_ tris: inout [SIMD3<Int32>], _ pts: [P]) {
        func orient(_ a: P, _ b: P, _ c: P) -> Double { (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) }
        // > 0 when d is inside the circle through a, b, c (counter-clockwise).
        func incircle(_ a: P, _ b: P, _ c: P, _ d: P) -> Double {
            let ax = a.x - d.x, ay = a.y - d.y, bx = b.x - d.x, by = b.y - d.y, cx = c.x - d.x, cy = c.y - d.y
            let a2 = ax * ax + ay * ay, b2 = bx * bx + by * by, c2 = cx * cx + cy * cy
            return ax * (by * c2 - b2 * cy) - ay * (bx * c2 - b2 * cx) + a2 * (bx * cy - by * cx)
        }
        var map: [UInt64: Int] = [:]
        map.reserveCapacity(tris.count * 3)
        for (i, t) in tris.enumerated() {
            for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { map[IndexedMesh.key(a, b)] = i }
        }
        var stack: [(Int32, Int32)] = []
        for t in tris { for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] where a < b { stack.append((a, b)) } }
        var budget = tris.count * 20
        while let (a, b) = stack.popLast(), budget > 0 {
            budget -= 1
            guard let ti = map[IndexedMesh.key(a, b)], let tj = map[IndexedMesh.key(b, a)], ti != tj else { continue }
            let c = other(tris[ti], a, b), d = other(tris[tj], a, b)
            let pa = pts[Int(a)], pb = pts[Int(b)], pc = pts[Int(c)], pd = pts[Int(d)]
            let scale = max(simd_distance_squared(pa, pb), 1e-12)
            guard incircle(pa, pb, pc, pd) > 1e-9 * scale * scale else { continue }
            // The new edge c-d must lie inside the quad.
            guard orient(pc, pa, pd) > 1e-12 * scale, orient(pd, pb, pc) > 1e-12 * scale else { continue }
            map[IndexedMesh.key(a, b)] = nil; map[IndexedMesh.key(b, a)] = nil
            tris[ti] = SIMD3(c, a, d); tris[tj] = SIMD3(d, b, c)
            for (i, t) in [(ti, tris[ti]), (tj, tris[tj])] {
                for (u, v) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { map[IndexedMesh.key(u, v)] = i }
            }
            stack += [(c, a), (a, d), (d, b), (b, c)]
        }
    }

    private static func other(_ t: SIMD3<Int32>, _ a: Int32, _ b: Int32) -> Int32 {
        for v in [t.x, t.y, t.z] where v != a && v != b { return v }
        return t.x
    }
}

/// Polyline helpers for building region outlines.
public enum Outline {
    public typealias P = SIMD2<Double>

    /// Points from `a` toward `b`, spaced at most `step` apart; `b` itself is left out.
    public static func line(_ a: P, _ b: P, step: Double) -> [P] {
        let n = max(1, Int(ceil(simd_distance(a, b) / step - 1e-9)))
        return (0..<n).map { a + (b - a) * (Double($0) / Double(n)) }
    }

    /// A polyline through `pts` with every segment split to at most `step`; the last point is left out.
    public static func path(_ pts: [P], step: Double) -> [P] {
        guard pts.count >= 2 else { return pts }
        return (0..<(pts.count - 1)).flatMap { line(pts[$0], pts[$0 + 1], step: step) }
    }

    /// Arc around `c` from angle `a0` to `a1` (radians; the sign of a1 - a0 gives the direction). The end point is left out.
    public static func arc(_ c: P, _ r: Double, _ a0: Double, _ a1: Double, step: Double) -> [P] {
        let n = max(2, Int(ceil(abs(a1 - a0) * r / step)))
        return (0..<n).map { k in
            let a = a0 + (a1 - a0) * Double(k) / Double(n)
            return c + r * P(cos(a), sin(a))
        }
    }
}
