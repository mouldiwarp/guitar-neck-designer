import Foundation

/// Everything that shapes the neck. The neck sits under the fretboard in the board's frame (x from the heel end
/// toward the nut, y across with the bass side positive, z up), its gluing face at z = 0; its width follows the
/// board's outline. Lengths are in mm; depths "with board" are what a luthier measures: neck plus fretboard.
public struct NeckParameters: Codable, Equatable, Sendable {
    public enum Joint: String, Codable, CaseIterable, Sendable {
        /// Fender style: a square heel screwed into a body pocket, flat headstock.
        case boltOn
        /// Gibson style: a tenon glued into a body mortise, usually with an angled headstock.
        case setNeck
    }

    public enum TrussRod: String, Codable, CaseIterable, Sendable {
        case none
        /// Adjusted from the heel through a spoke wheel under the end of the board.
        case spokeWheel
        /// Adjusted from the headstock end, through an access channel behind the nut.
        case headstockAccess
    }

    public var joint: Joint = .boltOn

    // MARK: Carve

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

    /// Bolt-on: length of the full-depth heel from the end of the neck. Set neck: length of the heel cap.
    public var heelLength: Double = 76.0
    /// Heel depth with the fretboard.
    public var heelDepth: Double = 32.0
    /// Length of the curve from the carve into the heel.
    public var heelTransition: Double = 45.0
    /// Set neck only: the tenon past the end of the board, its width and its depth below the board.
    public var tenonLength: Double = 45.0
    public var tenonWidth: Double = 40.0
    public var tenonDepth: Double = 18.0

    // MARK: Headstock

    /// Id of a shape in the headstock library.
    public var headstock: String = "builtin.paddle"
    /// Angle back from the neck plane, degrees: 0 for a flat (Fender) headstock, about 14 for a Gibson-style one.
    public var headstockAngle: Double = 0
    public var headstockThickness: Double = 14.0
    /// Flat headstocks only: how far the face drops below the gluing face (string trees still needed).
    public var headstockDrop: Double = 0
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
    /// Length of neck between the end of the board (or the nut) and where the headstock begins.
    public var nutLedge: Double = 5.0

    // MARK: Truss rod and reinforcement

    public var trussRod: TrussRod = .spokeWheel
    public var trussRodWidth: Double = 6.35
    public var trussRodDepth: Double = 11.0
    /// Distance from the nut end of the channel to the nut.
    public var trussRodNutGap: Double = 20.0
    /// Spoke wheel pocket (under the board's end notch): diameter and depth.
    public var wheelDiameter: Double = 19.0
    public var wheelDepth: Double = 13.0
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

    /// Typical starting points for each joint.
    public static func preset(_ joint: Joint) -> NeckParameters {
        var p = NeckParameters()
        p.joint = joint
        switch joint {
        case .boltOn:
            break
        case .setNeck:
            p.headstockAngle = 14
            p.headstockThickness = 15.5
            p.heelLength = 55
            p.heelDepth = 38
            p.heelTransition = 60
            p.trussRod = .headstockAccess
            p.voluteHeight = 0
            p.headstock = "builtin.threeAndThree"
        }
        return p
    }

    /// Problems that stop the neck being built, in plain words.
    public func problems(board: FretboardParameters) -> [String] {
        var e: [String] = []
        let t = board.thickness
        if depthFirstFret - t < 8 { e.append("The neck at the 1st fret must be at least 8 mm deeper than the board.") }
        if depthTwelfthFret - t < 8 { e.append("The neck at the 12th fret must be at least 8 mm deeper than the board.") }
        if !(1.2...5).contains(shapeFirstFret) || !(1.2...5).contains(shapeTwelfthFret) { e.append("Profile shape must be between 1.2 (V) and 5 (square).") }
        if heelDepth < max(depthFirstFret, depthTwelfthFret) { e.append("The heel must be at least as deep as the neck.") }
        if headstockThickness < 8 { e.append("The headstock must be at least 8 mm thick.") }
        if !(0...20).contains(headstockAngle) { e.append("Headstock angle must be between 0 and 20 degrees.") }
        if trussRod != .none {
            if trussRodDepth >= depthFirstFret - t - 4 { e.append("The truss rod channel leaves less than 4 mm of wood behind it at the 1st fret.") }
            if carbonSlots == 1 { e.append("A single centre carbon rod would cut through the truss rod: use two, or no truss rod.") }
        }
        if carbonSlots == 2, carbonSpacing - carbonWidth < trussRodWidth + 4, trussRod != .none {
            e.append("The carbon slots are too close to the truss rod channel.")
        }
        if joint == .setNeck, tenonWidth > board.lastFretWidth - 6 { e.append("The tenon must be at least 6 mm narrower than the board at the last fret.") }
        return e
    }
}
