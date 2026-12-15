import Foundation

/// A carve given as curves: the shape of the back's half-section at one or more frets, from a template or a trace.
///
/// Each side is a list of depth fractions at fixed points across the half-width (`CarveStation.grid`): 1 is the
/// depth on the centre line, 0 the shoulder under the board edge. The neck's depths (1st and 12th fret) still come
/// from the depth settings, so a shape can be made deeper or slimmer without changing it.
public struct CarveStation: Codable, Equatable, Sendable {
    /// Fret the section is at (fractional allowed: 0 is the nut).
    public var fret: Double
    /// Depth fractions at `grid`, centre line out to the treble edge (y < 0) and to the bass edge (y > 0).
    public var treble: [Double]
    public var bass: [Double]

    public init(fret: Double, treble: [Double], bass: [Double]) {
        self.fret = fret; self.treble = treble; self.bass = bass
    }

    /// Symmetric station.
    public init(fret: Double, curve: [Double]) { self.init(fret: fret, treble: curve, bass: curve) }

    /// Points across the half-width (0 centre line, 1 board edge), closer together toward the edge, where the
    /// back turns up into the shoulder fastest.
    public static let grid: [Double] = (0..<25).map { i in sin(Double.pi / 2 * Double(i) / 24) }

    /// Two-exponent superellipse sampled on the grid: f = (1 - r^a)^(1/b). `a` sets how broad and flat the back
    /// is (1.3 a V, 2 a C, 3+ a flat D); `b` how full the shoulders are (2 round, higher fuller and squarer).
    public static func curve(back a: Double, shoulders b: Double) -> [Double] {
        grid.map { r in pow(max(0, 1 - pow(r, max(1.05, a))), 1 / max(1.05, b)) }
    }

    /// Station from back / shoulder exponents, optionally different on the bass side.
    public static func shape(fret: Double, back a: Double, shoulders b: Double,
                             bassBack: Double? = nil, bassShoulders: Double? = nil) -> CarveStation {
        CarveStation(fret: fret, treble: curve(back: a, shoulders: b),
                     bass: curve(back: bassBack ?? a, shoulders: bassShoulders ?? b))
    }

    /// Depth fraction on one side at r (0...1 of the half-width), a monotone cubic through the samples so the
    /// back is smooth and never overshoots.
    public static func value(_ f: [Double], at r: Double) -> Double {
        let g = grid
        guard f.count == g.count else { return max(0, 1 - r * r) }
        let r = max(0, min(1, r))
        var i = 0
        while i < g.count - 2 && r > g[i + 1] { i += 1 }
        let h = g[i + 1] - g[i]
        func slope(_ k: Int) -> Double { (f[k + 1] - f[k]) / (g[k + 1] - g[k]) }
        // Fritsch–Carlson tangents; flat on the centre line so the two sides meet smoothly.
        func tangent(_ k: Int) -> Double {
            if k == 0 { return 0 }
            if k == g.count - 1 { return slope(k - 1) }
            let a = slope(k - 1), b = slope(k)
            guard a * b > 0 else { return 0 }
            let w1 = 2 * (g[k + 1] - g[k]) + (g[k] - g[k - 1]), w2 = (g[k + 1] - g[k]) + 2 * (g[k] - g[k - 1])
            return (w1 + w2) / (w1 / a + w2 / b)
        }
        let t = (r - g[i]) / h, t2 = t * t, t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * f[i] + (t3 - 2 * t2 + t) * h * tangent(i)
            + (-2 * t3 + 3 * t2) * f[i + 1] + (t3 - t2) * h * tangent(i + 1)
    }

    public var isValid: Bool {
        treble.count == Self.grid.count && bass.count == Self.grid.count
            && (treble + bass).allSatisfy { $0.isFinite && $0 >= -0.05 && $0 <= 1.5 }
    }
}

/// A carve template: a named shape and its depths with the board (without frets) at the 1st and 12th frets.
public struct CarveTemplate: Identifiable, Sendable {
    public var id: String
    public var family: String
    public var name: String
    public var depthFirst: Double
    public var depthTwelfth: Double
    /// Extra depth on the bass side, mm.
    public var asymmetry: Double = 0
    public var stations: [CarveStation]
    public var note: String
    /// The depths are of the neck alone, under the board: the board's thickness is added when applied.
    public var belowBoard = false

    /// Depths with the board on a board `boardThickness` thick.
    public func depths(boardThickness t: Double) -> (first: Double, twelfth: Double) {
        belowBoard ? (depthFirst + t, depthTwelfth + t) : (depthFirst, depthTwelfth)
    }

    /// Sets the carve of `neck` to this template, for a board `boardThickness` thick at the centre.
    public func apply(to neck: inout NeckParameters, boardThickness: Double = FretboardParameters().thickness) {
        let d = depths(boardThickness: boardThickness)
        neck.profile = .curves
        neck.carveStations = stations
        neck.carveFullness = 0
        neck.depthFirstFret = (d.first * 100).rounded() / 100
        neck.depthTwelfthFret = (d.twelfth * 100).rounded() / 100
        neck.asymmetry = asymmetry
        neck.carveName = "\(family) · \(name)"
    }
}

extension CarveTemplate {
    static func inch(_ v: Double) -> Double { (v * 25.4 * 10).rounded() / 10 }

    /// Two stations, at the 1st and 12th frets, from back / shoulder exponents.
    static func make(_ family: String, _ name: String, _ d1: Double, _ d12: Double,
                     first: (Double, Double), twelfth: (Double, Double), bassExtra: (Double, Double) = (0, 0),
                     asymmetry: Double = 0, note: String) -> CarveTemplate {
        let id = (family + "." + name).lowercased().filter { $0.isLetter || $0.isNumber || $0 == "." }
        return CarveTemplate(
            id: id, family: family, name: name, depthFirst: d1, depthTwelfth: d12, asymmetry: asymmetry,
            stations: [
                .shape(fret: 1, back: first.0, shoulders: first.1,
                       bassBack: first.0 + bassExtra.0, bassShoulders: first.1 + bassExtra.1),
                .shape(fret: 12, back: twelfth.0, shoulders: twelfth.1,
                       bassBack: twelfth.0 + bassExtra.0, bassShoulders: twelfth.1 + bassExtra.1),
            ], note: note)
    }

    /// Common production neck carves. Depths are published or widely measured figures, with the fretboard and
    /// without frets; makers vary them by era and model, so treat them as starting points.
    /// Brand names in library order.
    public static var families: [String] {
        var seen: [String] = []
        for t in library where !seen.contains(t.family) { seen.append(t.family) }
        return seen
    }

    /// The GM4 neck's own carve (from its FreeCAD loft): the Bézier sections sampled at frets along a 25.5"
    /// neck, the loft's two stations being 18 mm and 375 mm from the nut. `extra` mm deeper for the GM8 Horizon.
    static func gm(_ name: String, extra: Double, note: String) -> CarveTemplate {
        let L = 25.5 * 25.4
        let stations = [0.5, 2, 4, 6, 8, 10, 12, 15].map { fret -> CarveStation in
            let fromNut = L - L / pow(2, fret / 12)
            let f = max(0, min(1, (fromNut - 18) / (375 - 18)))
            let k = 0.8315 + (0.6610 - 0.8315) * f, m = 0.8667 + (0.9375 - 0.8667) * f
            let curve = CarveStation.grid.map { r in NeckModel.bezier(r, hw: 1, depth: 1, shoulder: 0, across: k, down: m) }
            return CarveStation(fret: fret, treble: curve, bass: curve)
        }
        let g = NeckParameters.gm4Depths
        var t = CarveTemplate(id: "gmguitars." + name.lowercased().filter { $0.isLetter || $0.isNumber },
                              family: "GM-Guitars", name: name, depthFirst: g.first + extra, depthTwelfth: g.twelfth + extra,
                              stations: stations, note: note)
        t.belowBoard = true
        return t
    }

    public static let library: [CarveTemplate] = [
        gm("GM4", extra: 0, note: "The GM4 neck's carve, from its FreeCAD model: 16.05 / 16.9 mm under the board at the 1st / 12th fret. Fuller toward the heel, a soft ridge on the centre line."),
        gm("GM8 Horizon", extra: 1, note: "The GM4 carve, 1 mm deeper: 17.05 / 17.9 mm under the board at the 1st / 12th fret."),
        make("Fender", "Modern C", inch(0.820), inch(0.870), first: (2.1, 2.0), twelfth: (2.1, 2.1),
             note: "Player / American Standard. An oval C, slim at the nut, little taper."),
        make("Fender", "Modern Deep C", inch(0.820), inch(0.920), first: (2.1, 2.1), twelfth: (2.2, 2.3),
             note: "Same as the Modern C at the nut, filling out toward the 12th."),
        make("Fender", "Modern D", inch(0.820), inch(0.870), first: (2.9, 2.1), twelfth: (3.0, 2.2),
             note: "American Ultra. Flatter back, rounder shoulders: a shallow D."),
        make("Fender", "'60s Oval C", inch(0.820), inch(0.900), first: (1.9, 2.0), twelfth: (2.0, 2.1),
             note: "Classic '60s Strat / Tele. Rounded C, soft shoulders."),
        make("Fender", "'50s Soft V", inch(0.850), inch(0.990), first: (1.35, 1.8), twelfth: (1.6, 2.0),
             note: "'57 Strat. A soft V at the nut, rounding toward a C up the neck."),
        make("Fender", "'51 U (Fat)", inch(0.950), inch(1.000), first: (2.6, 2.8), twelfth: (2.6, 2.9),
             note: "Early Tele / Esquire 'baseball bat': deep, with full shoulders all the way."),
        make("Fender", "'70s U", inch(0.820), inch(0.900), first: (2.5, 2.6), twelfth: (2.5, 2.7),
             note: "Thinner than the '50s U, but the same square-shouldered feel."),
        make("Gibson", "'50s Rounded", inch(0.880), inch(0.980), first: (2.2, 2.4), twelfth: (2.2, 2.5),
             note: "'59 / Vintage. A full, rounded C with moderate shoulders."),
        make("Gibson", "'60s SlimTaper", inch(0.810), inch(0.880), first: (2.0, 1.9), twelfth: (2.0, 2.0),
             note: "Thin C, more taper to the shoulders."),
        make("Gibson", "Asymmetrical SlimTaper", inch(0.820), inch(0.930), first: (2.0, 1.9), twelfth: (2.0, 2.0),
             bassExtra: (0.3, 0.5), asymmetry: 0.6,
             note: "SlimTaper with a fuller bass side and a slimmer treble side."),
        make("PRS", "Pattern Thin", 21.0, 22.6, first: (2.0, 2.0), twelfth: (2.0, 2.1),
             note: "Wide-thin feel, gentle taper."),
        make("PRS", "Pattern Regular", 21.4, 23.4, first: (2.2, 2.3), twelfth: (2.2, 2.4),
             note: "A fuller C than the Pattern Thin."),
        make("PRS", "Pattern Vintage", inch(0.875), 25.0, first: (2.3, 2.5), twelfth: (2.3, 2.6),
             note: "PRS's deepest: '50s-style fullness."),
        make("Ibanez", "Wizard III", 19.0, 21.0, first: (2.8, 2.0), twelfth: (2.9, 2.0),
             note: "Thin, flat D for fast playing."),
        make("Ibanez", "Super Wizard", 17.0, 19.0, first: (3.0, 1.9), twelfth: (3.0, 1.9),
             note: "Ibanez's thinnest: very flat back, slim shoulders."),
        make("Jackson", "Speed Neck", inch(0.790), inch(0.850), first: (2.4, 2.0), twelfth: (2.5, 2.0),
             note: "Thin C/D, Jackson's standard."),
        make("ESP", "Thin U", 20.0, 22.0, first: (2.6, 2.4), twelfth: (2.6, 2.5),
             note: "Thin overall, squarer shoulders."),
        make("Warmoth", "Standard Thin", inch(0.800), inch(0.850), first: (2.1, 2.0), twelfth: (2.1, 2.0),
             note: "Like a modern American Standard."),
        make("Warmoth", "Boatneck", inch(0.965), inch(0.965), first: (1.4, 1.9), twelfth: (1.45, 1.9),
             note: "As deep as the Fatback, but a V with small shoulders."),
        make("Warmoth", "Fatback", inch(0.965), inch(0.965), first: (2.6, 2.7), twelfth: (2.6, 2.7),
             note: "Warmoth's thickest, roundest profile; no taper."),
    ]
}
