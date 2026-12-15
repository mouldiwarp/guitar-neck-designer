import Foundation

/// Working out a carve from a drawing of the neck's section: an SVG or DXF from a CAD sketch, a CSV of measured
/// points, or a traced image (contour gauge, scan, photo), at a known fret.
///
/// The drawing is read as a cloud of points (x across, z up). The back is the lowest point in each column; its
/// shape between the centre and the edges becomes a curve station. Its size gives the width and depth, if the
/// drawing is to scale.
public enum ProfileTrace {
    public typealias P = SIMD2<Double>

    /// What the fit found.
    public struct Fit: Sendable {
        public var station: CarveStation
        /// Width of the section, and depths below its top: on the centre line, at the shoulders, and deepest;
        /// in the drawing's units.
        public var width: Double
        public var centreDepth: Double
        public var shoulderDepth: Double
        public var maxDepth: Double
        /// The drawing seems to show the whole section (a flat or radiused top across), not just the back.
        public var wholeSection: Bool
        /// The back line found, normalised: x from -1 (treble edge) to 1 (bass edge), z down from the top in units
        /// of the width (for previews).
        public var back: [P]
    }

    public enum TraceError: Error, CustomStringConvertible {
        case empty, tooSmall
        public var description: String {
            switch self {
            case .empty: return "No lines or points were found in the drawing."
            case .tooSmall: return "The drawing is too small or too thin to read a neck section from."
            }
        }
    }

    /// Fit a station at `fret` to drawn lines (polylines, z up). `bassOnRight`: the bass side is on the right
    /// of the drawing as given.
    public static func fit(_ lines: [[P]], fret: Double, bassOnRight: Bool = true) throws -> Fit {
        let pts = densify(lines)
        guard pts.count >= 3 else { throw TraceError.empty }
        let x0 = pts.map(\.x).min()!, x1 = pts.map(\.x).max()!
        let z0 = pts.map(\.y).min()!, top = pts.map(\.y).max()!
        let w = x1 - x0, h = top - z0
        guard w > 1e-9, h > 1e-9, h < 3 * w else { throw TraceError.tooSmall }
        // Lowest point in each column (where it actually is across), and whether a line runs near the top.
        let n = 160
        var low = [Double](repeating: .nan, count: n), lowX = [Double](repeating: .nan, count: n)
        var nearTop = [Bool](repeating: false, count: n)
        for q in pts {
            let i = min(n - 1, max(0, Int((q.x - x0) / w * Double(n))))
            let d = top - q.y
            if low[i].isNaN || d > low[i] { low[i] = d; lowX[i] = q.x }
            if d < 0.08 * h { nearTop[i] = true }
        }
        var xs: [Double] = [], ds: [Double] = []
        for i in 0..<n where !low[i].isNaN { xs.append((lowX[i] - x0) / w * 2 - 1); ds.append(low[i]) }
        guard xs.count >= 8 else { throw TraceError.tooSmall }
        // The shoulders: the bottoms of the side walls (or the ends of an open curve), right at the edges.
        let e = 0.0005 * w
        let edgeL = pts.filter { $0.x <= x0 + e }.map { top - $0.y }.max() ?? ds[0]
        let edgeR = pts.filter { $0.x >= x1 - e }.map { top - $0.y }.max() ?? ds[ds.count - 1]
        if xs[0] > -1 + 1e-9 { xs.insert(-1, at: 0); ds.insert(edgeL, at: 0) } else { ds[0] = edgeL }
        if xs[xs.count - 1] < 1 - 1e-9 { xs.append(1); ds.append(edgeR) } else { ds[ds.count - 1] = edgeR }
        // Light smoothing against a ragged (traced or scanned) line.
        var sm = ds
        if ds.count > 2 { for i in 1..<(ds.count - 1) { sm[i] = (ds[i - 1] + 2 * ds[i] + ds[i + 1]) / 4 } }
        let wholeSection = Double(nearTop.filter { $0 }.count) > 0.6 * Double(n)
        // Depth below the top at u from -1 (left edge) to 1 (right edge).
        func depthAt(_ u: Double) -> Double {
            var i = 0
            while i < xs.count - 2 && u > xs[i + 1] { i += 1 }
            let span = xs[i + 1] - xs[i]
            let t = span > 1e-12 ? max(0, min(1, (u - xs[i]) / span)) : 0
            return sm[i] + (sm[i + 1] - sm[i]) * t
        }
        let centre = depthAt(0)
        let left = sm[0], right = sm[sm.count - 1]
        func side(_ sign: Double, edge: Double) -> [Double] {
            CarveStation.grid.map { r in
                let span = centre - edge
                guard span > 1e-9 else { return 1 - r * r }
                return max(0, min(1.4, (depthAt(sign * r) - edge) / span))
            }
        }
        var tr = side(-1, edge: left), bs = side(1, edge: right)
        // The ends are the centre line and the shoulder by definition.
        tr[0] = 1; bs[0] = 1; tr[tr.count - 1] = 0; bs[bs.count - 1] = 0
        if !bassOnRight { swap(&tr, &bs) }
        let back = zip(xs, sm).map { P($0, $1 / w) }
        return Fit(station: CarveStation(fret: fret, treble: tr, bass: bs), width: w, centreDepth: centre,
                   shoulderDepth: (left + right) / 2, maxDepth: sm.max() ?? centre, wholeSection: wholeSection,
                   back: bassOnRight ? back : back.map { P(-$0.x, $0.y) }.reversed())
    }

    /// Points along the lines, no further apart than 1/400 of the drawing's size.
    static func densify(_ lines: [[P]]) -> [P] {
        let all = lines.flatMap { $0 }
        guard let fx = all.first else { return [] }
        var lo = fx, hi = fx
        for q in all { lo = SIMD2(min(lo.x, q.x), min(lo.y, q.y)); hi = SIMD2(max(hi.x, q.x), max(hi.y, q.y)) }
        let step = max(1e-9, max(hi.x - lo.x, hi.y - lo.y) / 400)
        var out: [P] = []
        for l in lines {
            guard let f = l.first else { continue }
            out.append(f)
            for (a, b) in zip(l, l.dropFirst()) {
                let k = Int((simd_distance_d(a, b) / step).rounded(.up))
                if k > 1 { for j in 1..<k { out.append(a + (b - a) * Double(j) / Double(k)) } }
                out.append(b)
            }
        }
        return out
    }

    static func simd_distance_d(_ a: P, _ b: P) -> Double { ((a - b) * (a - b)).sum().squareRoot() }

    // MARK: Images

    /// The largest 8-connected patch of dark pixels in a mask (row 0 at the top), as points with z up.
    /// Small specks, text and stray marks fall away; the section's line or silhouette is left.
    public static func points(mask: [Bool], width: Int, height: Int) -> [P] {
        guard mask.count == width * height, width > 0, height > 0 else { return [] }
        var label = [Int32](repeating: 0, count: mask.count)
        var best: [Int] = []
        var stack: [Int] = []
        var next: Int32 = 1
        for start in 0..<mask.count where mask[start] && label[start] == 0 {
            var comp: [Int] = []
            label[start] = next; stack.append(start)
            while let i = stack.popLast() {
                comp.append(i)
                let x = i % width, y = i / width
                for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, ny >= 0, nx < width, ny < height else { continue }
                    let j = ny * width + nx
                    if mask[j] && label[j] == 0 { label[j] = next; stack.append(j) }
                } }
            }
            if comp.count > best.count { best = comp }
            next += 1
        }
        return best.map { P(Double($0 % width) + 0.5, Double(height - $0 / width) - 0.5) }
    }

    /// Otsu's threshold of a list of grey levels 0...255: the level that best splits dark from light.
    public static func otsu(_ grey: [UInt8]) -> UInt8 {
        var hist = [Double](repeating: 0, count: 256)
        for g in grey { hist[Int(g)] += 1 }
        let total = Double(grey.count)
        let sumAll = (0..<256).reduce(0.0) { $0 + Double($1) * hist[$1] }
        var wB = 0.0, sumB = 0.0, best = 0.0, level = 127
        for t in 0..<256 {
            wB += hist[t]; if wB == 0 { continue }
            let wF = total - wB; if wF == 0 { break }
            sumB += Double(t) * hist[t]
            let mB = sumB / wB, mF = (sumAll - sumB) / wF
            let v = wB * wF * (mB - mF) * (mB - mF)
            if v > best { best = v; level = t }
        }
        return UInt8(level)
    }

    // MARK: Text formats

    /// Points from text: one "x, z" pair a line (commas, tabs or spaces), z up. Lines that aren't two numbers
    /// (headings, notes) are skipped; a blank line starts a new line of points.
    public static func parseCSV(_ text: String) -> [[P]] {
        var lines: [[P]] = [], cur: [P] = []
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let parts = raw.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\t" || $0 == " " })
                .compactMap { Double($0) }
            if parts.count >= 2 { cur.append(P(parts[0], parts[1])) }
            else if raw.trimmingCharacters(in: .whitespaces).isEmpty, !cur.isEmpty { lines.append(cur); cur = [] }
        }
        if !cur.isEmpty { lines.append(cur) }
        return lines
    }

    /// Lines from a DXF: LINE, LWPOLYLINE, POLYLINE/VERTEX, ARC, SPLINE (through its fit or control points),
    /// in the drawing's units, z up.
    public static func parseDXF(_ text: String) -> [[P]] {
        let rows = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var pairs: [(Int, String)] = []
        var i = 0
        while i + 1 < rows.count {
            if let c = Int(rows[i]) { pairs.append((c, rows[i + 1])) }
            i += 2
        }
        var lines: [[P]] = []
        var k = 0
        var poly: [P]? = nil
        while k < pairs.count {
            guard pairs[k].0 == 0 else { k += 1; continue }
            let type = pairs[k].1
            var j = k + 1
            var group: [(Int, Double)] = []
            while j < pairs.count && pairs[j].0 != 0 {
                if let v = Double(pairs[j].1) { group.append((pairs[j].0, v)) }
                j += 1
            }
            func vals(_ c: Int) -> [Double] { group.filter { $0.0 == c }.map(\.1) }
            func first(_ c: Int) -> Double? { group.first { $0.0 == c }?.1 }
            switch type {
            case "LINE":
                if let a = first(10), let b = first(20), let c = first(11), let d = first(21) { lines.append([P(a, b), P(c, d)]) }
            case "LWPOLYLINE":
                let xs = vals(10), ys = vals(20)
                var l = zip(xs, ys).map { P($0, $1) }
                if let f = first(70), Int(f) & 1 == 1, let s = l.first { l.append(s) }
                if l.count > 1 { lines.append(l) }
            case "POLYLINE": poly = []
            case "VERTEX": if let a = first(10), let b = first(20) { poly?.append(P(a, b)) }
            case "SEQEND": if let l = poly, l.count > 1 { lines.append(l) }; poly = nil
            case "ARC":
                if let cx = first(10), let cy = first(20), let r = first(40), let a0 = first(50), var a1 = first(51) {
                    if a1 < a0 { a1 += 360 }
                    let m = max(2, Int((a1 - a0) / 3))
                    lines.append((0...m).map { s in
                        let a = (a0 + (a1 - a0) * Double(s) / Double(m)) * .pi / 180
                        return P(cx + r * cos(a), cy + r * sin(a))
                    })
                }
            case "SPLINE":
                let fx = vals(11), fy = vals(21)
                let l = fx.count > 1 ? zip(fx, fy).map { P($0, $1) } : zip(vals(10), vals(20)).map { P($0, $1) }
                if l.count > 1 { lines.append(fx.count > 1 ? l : bSplineApprox(l)) }
            default: break
            }
            k = j
        }
        return lines
    }

    /// A curve near a spline's control polygon (corner cutting), close enough for a profile.
    static func bSplineApprox(_ c: [P]) -> [P] {
        var p = c
        for _ in 0..<4 where p.count > 2 {
            var q: [P] = [p[0]]
            for (a, b) in zip(p, p.dropFirst()) { q.append(a * 0.75 + b * 0.25); q.append(a * 0.25 + b * 0.75) }
            q.append(p[p.count - 1])
            p = q
        }
        return p
    }

    /// Lines from an SVG: path, polyline, polygon, line, rect and ellipse/circle elements, flipped so z is up,
    /// scaled to mm when the document gives its size in mm (or by 96 px to the inch otherwise). Transforms on
    /// elements are not applied.
    public static func parseSVG(_ text: String) -> (lines: [[P]], mmPerUnit: Double) {
        var lines: [[P]] = []
        func attr(_ tag: String, _ name: String) -> String? {
            guard let r = tag.range(of: #"(?<![\w-])"# + name + #"\s*=\s*["']([^"']*)["']"#, options: .regularExpression) else { return nil }
            let s = String(tag[r])
            guard let q = s.firstIndex(where: { $0 == "\"" || $0 == "'" }) else { return nil }
            return String(s[s.index(after: q)..<s.index(before: s.endIndex)])
        }
        func nums(_ s: String) -> [Double] {
            let re = try! NSRegularExpression(pattern: #"[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?"#)
            return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range, in: s).flatMap { Double(s[$0]) } }
        }
        let tagRe = try! NSRegularExpression(pattern: #"<(path|polyline|polygon|line|rect|circle|ellipse|svg)\b[^>]*>"#,
                                             options: [.caseInsensitive])
        var scale = 25.4 / 96
        for m in tagRe.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text), let nr = Range(m.range(at: 1), in: text) else { continue }
            let tag = String(text[r]), name = text[nr].lowercased()
            switch name {
            case "svg":
                if let w = attr(tag, "width"), let vb = attr(tag, "viewBox") {
                    let v = nums(vb), wn = nums(w).first ?? 0
                    if v.count == 4, v[2] > 0, wn > 0 {
                        let unit: Double = w.hasSuffix("mm") ? 1 : w.hasSuffix("cm") ? 10 : w.hasSuffix("in") ? 25.4
                            : w.hasSuffix("pt") ? 25.4 / 72 : 25.4 / 96
                        scale = wn * unit / v[2]
                    }
                } else if let w = attr(tag, "width"), w.hasSuffix("mm") { scale = 1 }
            case "path": if let d = attr(tag, "d") { lines += pathLines(d) }
            case "polyline", "polygon":
                if let ps = attr(tag, "points") {
                    let v = nums(ps)
                    var l = stride(from: 0, to: v.count - 1, by: 2).map { P(v[$0], v[$0 + 1]) }
                    if name == "polygon", let f = l.first { l.append(f) }
                    if l.count > 1 { lines.append(l) }
                }
            case "line":
                let v = ["x1", "y1", "x2", "y2"].map { attr(tag, $0).flatMap { nums($0).first } ?? 0 }
                lines.append([P(v[0], v[1]), P(v[2], v[3])])
            case "rect":
                let v = ["x", "y", "width", "height"].map { attr(tag, $0).flatMap { nums($0).first } ?? 0 }
                if v[2] > 0, v[3] > 0 {
                    lines.append([P(v[0], v[1]), P(v[0] + v[2], v[1]), P(v[0] + v[2], v[1] + v[3]), P(v[0], v[1] + v[3]), P(v[0], v[1])])
                }
            case "circle", "ellipse":
                let cx = attr(tag, "cx").flatMap { nums($0).first } ?? 0, cy = attr(tag, "cy").flatMap { nums($0).first } ?? 0
                let rx = (attr(tag, "rx") ?? attr(tag, "r")).flatMap { nums($0).first } ?? 0
                let ry = (attr(tag, "ry") ?? attr(tag, "r")).flatMap { nums($0).first } ?? 0
                if rx > 0, ry > 0 { lines.append((0...72).map { i in let a = Double(i) * .pi / 36; return P(cx + rx * cos(a), cy + ry * sin(a)) }) }
            default: break
            }
        }
        // SVG's y runs down: flip so z is up.
        return (lines.map { $0.map { P($0.x, -$0.y) } }, scale)
    }

    /// Lines of an SVG path's d attribute; curves are sampled, arcs are taken as straight to their end.
    static func pathLines(_ d: String) -> [[P]] {
        var tokens: [String] = []
        let re = try! NSRegularExpression(pattern: #"[MmLlHhVvCcSsQqTtAaZz]|[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?"#)
        for m in re.matches(in: d, range: NSRange(d.startIndex..., in: d)) {
            if let r = Range(m.range, in: d) { tokens.append(String(d[r])) }
        }
        var lines: [[P]] = [], cur: [P] = []
        var p = P(0, 0), start = P(0, 0), lastCtl: P? = nil
        var cmd: Character = "M"
        var i = 0
        func num() -> Double? {
            guard i < tokens.count, let v = Double(tokens[i]) else { return nil }
            i += 1; return v
        }
        func pt(_ rel: Bool) -> P? {
            guard let a = num(), let b = num() else { return nil }
            return rel ? p + P(a, b) : P(a, b)
        }
        func bez(_ pts: [P]) {
            for s in 1...16 {
                let t = Double(s) / 16, u = 1 - t
                if pts.count == 4 {
                    cur.append(pts[0] * (u * u * u) + pts[1] * (3 * u * u * t) + pts[2] * (3 * u * t * t) + pts[3] * (t * t * t))
                } else {
                    cur.append(pts[0] * (u * u) + pts[1] * (2 * u * t) + pts[2] * (t * t))
                }
            }
        }
        while i < tokens.count {
            if let c = tokens[i].first, c.isLetter { cmd = c; i += 1 }
            let rel = cmd.isLowercase
            switch cmd.uppercased().first! {
            case "M":
                guard let q = pt(rel) else { i += 1; continue }
                if cur.count > 1 { lines.append(cur) }
                cur = [q]; p = q; start = q; lastCtl = nil
                cmd = rel ? "l" : "L"
            case "L":
                guard let q = pt(rel) else { i += 1; continue }
                cur.append(q); p = q; lastCtl = nil
            case "H":
                guard let v = num() else { i += 1; continue }
                p = P(rel ? p.x + v : v, p.y); cur.append(p); lastCtl = nil
            case "V":
                guard let v = num() else { i += 1; continue }
                p = P(p.x, rel ? p.y + v : v); cur.append(p); lastCtl = nil
            case "C":
                guard let a = pt(rel), let b = pt(rel), let q = pt(rel) else { i += 1; continue }
                bez([p, a, b, q]); p = q; lastCtl = b
            case "S":
                guard let b = pt(rel), let q = pt(rel) else { i += 1; continue }
                let a = lastCtl.map { p * 2 - $0 } ?? p
                bez([p, a, b, q]); p = q; lastCtl = b
            case "Q":
                guard let a = pt(rel), let q = pt(rel) else { i += 1; continue }
                bez([p, a, q]); p = q; lastCtl = a
            case "T":
                guard let q = pt(rel) else { i += 1; continue }
                let a = lastCtl.map { p * 2 - $0 } ?? p
                bez([p, a, q]); p = q; lastCtl = a
            case "A":
                guard num() != nil, num() != nil, num() != nil, num() != nil, num() != nil, let q = pt(rel) else { i += 1; continue }
                cur.append(q); p = q; lastCtl = nil
            case "Z":
                cur.append(start); p = start; lastCtl = nil
                if cur.count > 1 { lines.append(cur) }
                cur = [start]
                if i < tokens.count, let c = tokens[i].first, !c.isLetter { cmd = "L" }
            default: i += 1
            }
        }
        if cur.count > 1 { lines.append(cur) }
        return lines
    }

    // MARK: Several sections

    /// Depths with the board at the 1st and 12th frets from depths measured at other frets: a straight line
    /// through them (least squares), or the one depth carried at the current taper.
    public static func depths(at frets: [(fret: Double, depth: Double)], x: (Double) -> Double,
                              currentTaper: Double) -> (first: Double, twelfth: Double) {
        let x1 = x(1), x12 = x(12)
        guard let only = frets.first else { return (0, 0) }
        if frets.count == 1 {
            let slope = currentTaper / (x12 - x1)
            let d1 = only.depth + slope * (x1 - x(only.fret))
            return (d1, d1 + currentTaper)
        }
        let xs = frets.map { x($0.fret) }, ys = frets.map(\.depth)
        let mx = xs.reduce(0, +) / Double(xs.count), my = ys.reduce(0, +) / Double(ys.count)
        let sxx = zip(xs, xs).map { ($0 - mx) * ($1 - mx) }.reduce(0, +)
        let sxy = zip(xs, ys).map { ($0 - mx) * ($1 - my) }.reduce(0, +)
        let b = sxx > 1e-9 ? sxy / sxx : 0
        return (my + b * (x1 - mx), my + b * (x12 - mx))
    }
}
