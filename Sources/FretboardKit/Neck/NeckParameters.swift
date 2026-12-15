import Foundation

/// Everything that shapes the neck. The neck sits under the fretboard in the board's frame (x from the heel end
/// toward the nut, y across with the bass side positive, z up), its gluing face at z = 0; its width follows the
/// board's outline. Lengths are in mm; depths "with board" are what a luthier measures: neck plus fretboard.
public struct NeckParameters: Codable, Equatable, Sendable {
    public enum TrussRod: String, Codable, CaseIterable, Sendable {
        case none
        /// Adjusted from the heel through a spoke wheel under the end of the board.
        case spokeWheel
        /// Adjusted from the headstock end, through an access channel behind the nut.
        case headstockAccess
    }

    /// The family of curve the back is carved to.
    public enum CarveProfile: String, Codable, CaseIterable, Sendable {
        /// A superellipse set by the shape numbers: V, C, D or U.
        case round
        /// The GM4 neck's carve: each side a quadratic Bézier from the centre to the shoulder, as lofted in the
        /// GM4 FreeCAD model. Fuller toward the heel, a little more tapered at the nut; a soft ridge on the centre line.
        case gm4
        /// Curves at one or more frets, from a template or a traced drawing (`carveStations`).
        case curves
    }

    // MARK: Carve

    public var profile: CarveProfile = .round
    /// GM4 carve fullness: 0 is the GM4 shape; up to +1 fuller (toward square), down to -1 slimmer (toward a V).
    public var gm4Fullness: Double = 0
    /// GM4 depths below the board (no board), measured from the FreeCAD models: at the 1st and 12th frets.
    /// The GM8 Horizon is the same shape, 1 mm deeper.
    public static let gm4Depths = (first: 16.05, twelfth: 16.9)

    /// Curves carve: the half-sections at the frets they were taken at, blended along the neck (fret order).
    public var carveStations: [CarveStation] = []
    /// Curves carve: 0 as given; up to +1 fuller, down to -1 slimmer (toward a V).
    public var carveFullness: Double = 0
    /// Curves carve: where the curves came from (template name or "Traced"), shown in the panel.
    public var carveName: String = ""

    /// Neck depth with the fretboard, at the 1st and 12th frets.
    public var depthFirstFret: Double = 21.0
    public var depthTwelfthFret: Double = 23.0
    /// Profile shape (superellipse exponent): 2 is a round C, 2.5 to 3 a fuller D or U, under 2 a V.
    public var shapeFirstFret: Double = 2.3
    public var shapeTwelfthFret: Double = 2.5
    /// Extra depth on the bass side (negative: treble side), for asymmetric carves; 0 is symmetric.
    public var asymmetry: Double = 0
    /// Height of the flat strip on each side under the board edge, before the carve starts curving.
    public var shoulder: Double = 1.0

    // MARK: Heel

    /// Length of the full-depth (bolt-on) heel from the end of the neck.
    public var heelLength: Double = 76.0
    /// Heel depth with the fretboard.
    public var heelDepth: Double = 32.0
    /// Length of the curve from the carve into the heel.
    public var heelTransition: Double = 45.0

    // MARK: Headstock

    /// Id of a shape in the headstock library.
    public var headstock: String = "builtin.gm4"
    /// Angled (tilted back from the neck plane) or flat (Fender style).
    public var headstockAngled: Bool = false
    /// Angled headstocks: the angle back from the neck plane, degrees. Kept while flat, so switching back restores it.
    public var headstockAngle: Double = 13
    public var headstockThickness: Double = 14.5
    /// Flat headstocks only: how far the face drops below the gluing face, Fender style (9 mm on the Pedro Bexiga
    /// neck), and the radius of the curve that takes the face down: it leaves the neck face at the nut end of the
    /// board (plus any straight past the nut) and meets the headstock face tangentially.
    public var headstockDrop: Double = 9
    public var headstockDropRadius: Double = 39
    /// Flat headstocks only: the back curves from the neck carve down to the headstock's back between the 1st fret
    /// and the nut, so the neck is never thinner than the headstock there. Where the curve starts, as a percentage
    /// of the way from the nut back toward the 1st fret (100: from the 1st fret, the most gradual).
    public var headstockBackBlend: Double = 100
    /// Length of the curve from the carve into the headstock.
    public var headstockTransition: Double = 35.0
    /// Angled headstocks: extra depth of the volute behind the nut; 0 for none.
    public var voluteHeight: Double = 0
    /// Placement of the shape: along the neck, across it, turn (degrees) and mirror (left-handed shapes).
    public var headstockOffset: Double = 0
    public var headstockShift: Double = 0
    public var headstockRotation: Double = 0
    public var headstockMirrored: Bool = false
    /// Tuner hole diameter, where the shape has holes. Drilled through on flat headstocks only.
    public var tunerHoleDiameter: Double = 10.0
    /// Angled headstocks: each tuner hole is marked instead, with a shallow hole cut by a small bit, to start the
    /// drill in the right place. Diameter of the marking bit, and the mark's depth at its centre (0: no marks).
    public var tunerMarkDiameter: Double = 4.0
    public var tunerMarkDepth: Double = 2.0
    /// Length of neck between the end of the board (or the nut) and where the headstock begins.
    public var nutLedge: Double = 0

    // MARK: Truss rod and reinforcement

    public var trussRod: TrussRod = .spokeWheel
    public var trussRodWidth: Double = 6.35
    public var trussRodDepth: Double = 9.5
    /// Distance from the nut end of the channel to the nut. No longer used: the channel follows the rod length.
    public var trussRodNutGap: Double = 20.0
    /// Rod length, measured from the adjuster end. 0 = by scale: 440 mm for 25.5", 420 mm for 24.75".
    public var trussRodLength: Double = 0
    /// The rod's flared adjuster end, at the spoke wheel (or at the headstock access): wider and deeper than the channel.
    public var adjusterWidth: Double = 9.25
    public var adjusterDepth: Double = 11.4
    public var adjusterLength: Double = 60.0
    /// Spoke wheel diameter: the recess must be deep enough to take it, and is widened past the board's cutout
    /// if the wheel needs it (the board hides the extra).
    public var wheelDiameter: Double = 20.0
    /// Spoke-wheel recess depth below the gluing face; at the heel's full depth or more it cuts right through.
    /// Its length matches the board's cutout; its width is the cutout's, or the wheel's plus 1 mm if wider.
    public var wheelDepth: Double = 18.0
    /// Headstock access: channel width and length past the nut.
    public var accessWidth: Double = 10.0
    public var accessLength: Double = 30.0

    /// Carbon fibre rods: 0, 1 (centre, under the truss rod: not with a rod) or 2 (either side of the rod).
    public var carbonSlots: Int = 0
    public var carbonWidth: Double = 3.2
    public var carbonDepth: Double = 9.5
    /// Distance between the centres of a pair of slots.
    public var carbonSpacing: Double = 24.0
    /// Slots stop this far short of each end of the shaft.
    public var carbonEndGap: Double = 25.0

    public init() {}

    /// Where the rod starts, from the end of the board: the back wall of the spoke-wheel recess, which matches
    /// the board's cutout depth.
    public func trussRodStart(notch: Double) -> Double { notch }

    /// How deep the spoke-wheel recess must go: the wheel turns on the rod's centre line (the middle of the
    /// adjuster end), plus 1 mm clearance below it.
    public var wheelDepthNeeded: Double {
        max(adjusterDepth, trussRodDepth) - max(adjusterWidth, trussRodWidth) / 2 + wheelDiameter / 2 + 1
    }

    /// The rod length used: the set length, or 440 mm for scales of 25" and over, 420 mm below.
    public func rodLength(scale: Double) -> Double {
        trussRodLength > 0 ? trussRodLength : (scale >= 635 ? 440 : 420)
    }

    /// Problems that stop the neck being built, in plain words.
    public func problems(board: FretboardParameters) -> [String] {
        var e: [String] = []
        let t = board.thickness
        if depthFirstFret - t < 8 { e.append("The neck at the 1st fret must be at least 8 mm deeper than the board.") }
        if depthTwelfthFret - t < 8 { e.append("The neck at the 12th fret must be at least 8 mm deeper than the board.") }
        if !(1.2...5).contains(shapeFirstFret) || !(1.2...5).contains(shapeTwelfthFret) { e.append("Profile shape must be between 1.2 (V) and 5 (square).") }
        if profile == .gm4, !(-1...1).contains(gm4Fullness) { e.append("GM4 fullness must be between -1 and 1.") }
        if profile == .curves {
            if carveStations.isEmpty { e.append("Pick a carve template or import a traced profile for the curves carve.") }
            if carveStations.contains(where: { !$0.isValid }) { e.append("A carve curve is damaged: pick a template or import it again.") }
            if !(-1...1).contains(carveFullness) { e.append("Carve fullness must be between -1 and 1.") }
        }
        if heelDepth < max(depthFirstFret, depthTwelfthFret) { e.append("The heel must be at least as deep as the neck.") }
        if headstockThickness < 8 { e.append("The headstock must be at least 8 mm thick.") }
        if !headstockAngled {
            if !(0...20).contains(headstockDrop) { e.append("The headstock step-down must be between 0 and 20 mm.") }
            if headstockDrop > 0, headstockDropRadius < headstockDrop { e.append("The step-down curve radius must be at least the step-down.") }
        }
        if !headstockAngled, !(10...100).contains(headstockBackBlend) {
            e.append("The back curve must start between 10% and 100% of the way from the nut to the 1st fret.")
        }
        if nutLedge < 0 { e.append("The straight past the nut can't be negative.") }
        if headstockAngled, !(1...20).contains(headstockAngle) { e.append("Headstock angle must be between 1 and 20 degrees.") }
        if headstockAngled, tunerMarkDepth > 0 {
            if !(1...12).contains(tunerMarkDiameter) { e.append("The tuner marking bit must be between 1 and 12 mm.") }
            if tunerMarkDepth > min(6, headstockThickness - 4) { e.append("Tuner marks must be no deeper than 6 mm, and leave 4 mm of headstock behind them.") }
        }
        if tunerMarkDepth < 0 { e.append("Tuner mark depth can't be negative (0 turns the marks off).") }
        if trussRod != .none {
            if trussRodDepth >= depthFirstFret - t - 4 { e.append("The truss rod channel leaves less than 4 mm of wood behind it at the 1st fret.") }
            if adjusterWidth < trussRodWidth || adjusterDepth < trussRodDepth {
                e.append("The adjuster end must be at least as wide and as deep as the channel.")
            }
            if adjusterDepth >= heelDepth - t - 4 { e.append("The adjuster end leaves less than 4 mm of wood behind it.") }
            if trussRodLength < 0 { e.append("The rod length can't be negative (0 picks it from the scale).") }
            if adjusterLength <= 0 || adjusterLength >= rodLength(scale: board.scaleLength) {
                e.append("The adjuster end must be longer than 0 and shorter than the rod.")
            }
            if carbonSlots == 1 { e.append("A single centre carbon rod would cut through the truss rod: use two, or no truss rod.") }
        }
        if carbonSlots == 2, carbonSpacing - carbonWidth < trussRodWidth + 4, trussRod != .none {
            e.append("The carbon slots are too close to the truss rod channel.")
        }
        return e
    }

    /// Spoke-wheel concerns: worth a warning, but the neck is still built as set.
    public func spokeWheelWarnings(board: FretboardParameters) -> [String] {
        guard trussRod == .spokeWheel else { return [] }
        var w: [String] = []
        let L = FretboardLayout(board)
        if wheelDepth < wheelDepthNeeded - 1e-9 {
            w.append(String(format: "The wheel recess is %.1f mm down; a %.0f mm spoke wheel needs about %.1f mm.", wheelDepth, wheelDiameter, wheelDepthNeeded))
        }
        let end = trussRodStart(notch: L.notchDepth) + rodLength(scale: board.scaleLength)
        if end > L.xNut - 5 {
            w.append(String(format: "The %.0f mm rod runs to %.0f mm from the nut: the channel stops 5 mm short of it.",
                            rodLength(scale: board.scaleLength), L.xNut - end))
        }
        return w
    }
}
