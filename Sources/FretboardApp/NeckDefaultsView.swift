import SwiftUI
import FretboardKit

/// "1st", "2nd", "3rd", "15th"…
func ordinal(_ n: Int) -> String {
    let tens = (n / 10) % 10, ones = n % 10
    let suffix = tens == 1 ? "th" : ones == 1 ? "st" : ones == 2 ? "nd" : ones == 3 ? "rd" : "th"
    return "\(n)\(suffix)"
}

/// The neck's defaults: every neck setting, editable, and alongside them, locked, the values the neck takes from
/// the fretboard defaults or works out from its own settings. The values here start each new project's neck.
struct NeckDefaultsView: View {
    @EnvironmentObject var project: ProjectController
    @ObservedObject private var defaults = AppDefaults.shared

    private typealias KP<V> = WritableKeyPath<NeckParameters, V>

    private var neck: NeckParameters { defaults.file.project.neck }
    /// The fretboard defaults: the neck is built to match this board.
    private var board: FretboardParameters { defaults.file.project.params }
    private var layout: FretboardLayout { FretboardLayout(board) }
    private var shapes: [HeadstockShape] { HeadstockLibrary.all(board: layout, neck: neck) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        column { c1 }; column { c2 }; column { c3 }; column { c4 }
                    }
                    .frame(minWidth: 1180)
                    HStack(alignment: .top, spacing: 12) {
                        column { c1; c2 }
                        column { c3; c4 }
                    }
                }
            }
            .padding(14)
        }
    }

    // MARK: Layout

    private func column<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) { content() }
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var c1: some View {
        card("Carve") { carve }
    }

    @ViewBuilder private var c2: some View {
        card("Heel") { heel }
        card("Headstock") { headstock }
    }

    @ViewBuilder private var c3: some View {
        card("Truss rod") { trussRod }
        card("Carbon fibre") { carbon }
    }

    @ViewBuilder private var c4: some View {
        card("From the fretboard", derived: true) { fromBoard }
        card("Worked out", derived: true) { workedOut }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Neck defaults for new projects").font(Theme.headingBold(14)).foregroundStyle(Theme.offwhite)
                Text("Changes are saved as you type and used by every new project (⌘N) and the next launch. They don't change the project that is open; use “Apply to open project” for that. The fretboard has its own page, Fretboard Defaults.")
                    .font(Theme.heading(10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(Theme.haze)
                    Text("Locked values in blue are taken from the fretboard defaults or worked out from the settings here. They can't be edited on this page: change what they come from.")
                        .font(Theme.heading(10.5)).foregroundStyle(Theme.haze).fixedSize(horizontal: false, vertical: true)
                }
                if let e = defaults.loadError { Text(e).font(Theme.heading(10.5)).foregroundStyle(Theme.danger) }
            }
            Spacer()
            LatchButton(title: "USE OPEN PROJECT'S NECK", on: false, height: 24) { adoptOpenProject() }.frame(width: 180)
            LatchButton(title: "APPLY TO OPEN PROJECT", on: false, height: 24) { applyToOpenProject() }.frame(width: 170)
            LatchButton(title: "RESET TO FACTORY", on: false, tint: Theme.danger, height: 24) { reset() }
                .frame(width: 140).disabled(defaults.isNeckFactory).opacity(defaults.isNeckFactory ? 0.4 : 1)
        }
    }

    private func confirm(_ message: String, _ info: String, button: String) -> Bool {
        let a = NSAlert()
        a.messageText = message; a.informativeText = info
        a.addButton(withTitle: button); a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }

    private func reset() {
        if confirm("Reset every neck default to the factory value?", "Your saved neck defaults will be replaced. The fretboard defaults and open projects are not changed.", button: "Reset") {
            defaults.resetNeckToFactory()
        }
    }

    private func adoptOpenProject() {
        if confirm("Use the open project's neck as your neck defaults?", "Every neck setting in the open project becomes the starting point of new projects' necks.", button: "Use as defaults") {
            defaults.adoptNeck(project.neck)
        }
    }

    private func applyToOpenProject() {
        if confirm("Apply the neck defaults to the open project?", "The open project's neck settings are replaced by the neck defaults. The fretboard is not changed. You can undo this by not saving.", button: "Apply") {
            project.applyNeckDefaults()
        }
    }

    // MARK: Sections

    private var carve: some View {
        Group {
            num("Depth at 1st fret (with board)", \.depthFirstFret)
            num("Depth at 12th fret (with board)", \.depthTwelfthFret)
            HStack(spacing: 4) {
                ForEach([NeckParameters.CarveProfile.round, .curves], id: \.self) { c in
                    LatchButton(title: c == .round ? "ROUND (V TO U)" : "TEMPLATE / TRACED", on: neck.profile == c) {
                        if c == .curves && neck.carveStations.isEmpty, let t = CarveTemplate.library.first {
                            t.apply(to: &defaults.file.project.neck, boardThickness: board.thickness)
                        } else { defaults.file.project.neck.profile = c }
                    }
                }
            }
            templateMenu
            if neck.profile == .curves {
                HStack {
                    FieldCaption("Carve")
                    Spacer()
                    Text(neck.carveName.isEmpty ? "Custom" : neck.carveName)
                        .font(Theme.caption(10.5)).foregroundStyle(Theme.amber).lineLimit(1)
                }
                num("Fullness (0 = as drawn)", \.carveFullness, "")
            } else if neck.profile == .round {
                num("Shape at 1st fret", \.shapeFirstFret, "")
                num("Shape at 12th fret", \.shapeTwelfthFret, "")
                note("Shape: 1.5 V · 2 C (oval) · 2.5 full C · 3.5+ U (chunky)")
            }
            num("Bass side extra depth", \.asymmetry)
            num("Shoulder under board edge", \.shoulder)
        }
    }

    private var templateMenu: some View {
        HStack {
            FieldCaption("Start from")
            Spacer()
            Menu {
                ForEach(CarveTemplate.families, id: \.self) { f in
                    Section(f) {
                        ForEach(CarveTemplate.library.filter { $0.family == f }) { t in
                            let d = t.depths(boardThickness: board.thickness)
                            Button(String(format: "%@  ·  %.1f / %.1f mm", t.name, d.first, d.twelfth)) {
                                t.apply(to: &defaults.file.project.neck, boardThickness: board.thickness)
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("NECK TEMPLATES").font(Theme.caption(10.5)).tracking(0.8).foregroundStyle(Theme.amber)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8)).foregroundStyle(Theme.gold)
                }
                .padding(.horizontal, 8).padding(.vertical, 3).contentShape(Rectangle()).gmWell()
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
    }

    private var heel: some View {
        Group {
            LampStepper(title: "Body joins at fret",
                        value: Binding(get: { neck.bodyJoinFret }, set: { defaults.file.project.neck.bodyJoinFret = $0 }),
                        range: 2...max(2, board.fretCount))
            num("Heel depth (with board)", \.heelDepth)
            num("Heel curve length", \.heelTransition)
            note("The heel is flat to halfway between the fret before the join and the join fret, for carving by hand to suit the body.")
        }
    }

    private var headstock: some View {
        Group {
            HStack {
                FieldCaption("Shape")
                Spacer()
                Menu {
                    ForEach(shapes) { s in Button(s.name) { defaults.file.project.neck.headstock = s.id } }
                } label: {
                    HStack(spacing: 6) {
                        Text(shapes.first { $0.id == neck.headstock }?.name ?? "Missing")
                            .font(Theme.caption(10.5)).foregroundStyle(Theme.amber)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 8)).foregroundStyle(Theme.gold)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 3).contentShape(Rectangle()).gmWell()
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            }
            num("Thickness", \.headstockThickness)
            num("Face below neck face", \.headstockDrop)
            num("Step-down curve radius", \.headstockDropRadius)
            num("Back curve starts (nut → 1st fret)", \.headstockBackBlend, "%")
            NutLedgeField(override: Binding(get: { neck.nutLedgeOverride }, set: { defaults.file.project.neck.nutLedgeOverride = $0 }), fenderNut: board.fenderNut)
            flag("Mirror (left-handed)", \.headstockMirrored)
        }
    }

    private var trussRod: some View {
        Group {
            HStack(spacing: 4) {
                ForEach(NeckParameters.TrussRod.allCases, id: \.self) { r in
                    LatchButton(title: r == .none ? "NONE" : r == .spokeWheel ? "SPOKE WHEEL" : "HEADSTOCK",
                                on: neck.trussRod == r) { defaults.file.project.neck.trussRod = r }
                }
            }
            if neck.trussRod != .none {
                num("Channel width", \.trussRodWidth)
                num("Channel depth", \.trussRodDepth)
                num("Rod length (0 = by scale)", \.trussRodLength)
                num("Adjuster end width", \.adjusterWidth)
                num("Adjuster end depth", \.adjusterDepth)
                num("Adjuster end length", \.adjusterLength)
            }
            if neck.trussRod == .spokeWheel {
                num("Wheel diameter", \.wheelDiameter)
                num("Wheel recess depth (down)", \.wheelDepth)
            }
            if neck.trussRod == .headstockAccess {
                num("Access slot width", \.accessWidth)
                num("Access slot past nut", \.accessLength)
            }
        }
    }

    private var carbon: some View {
        Group {
            LampStepper(title: "Slots",
                        value: Binding(get: { neck.carbonSlots }, set: { defaults.file.project.neck.carbonSlots = $0 }),
                        range: 0...2)
            if neck.carbonSlots > 0 {
                num("Slot width", \.carbonWidth)
                num("Slot depth", \.carbonDepth)
                if neck.carbonSlots == 2 { num("Spacing (centres)", \.carbonSpacing) }
                num("Stop short of each end", \.carbonEndGap)
            }
        }
    }

    /// Taken straight from the fretboard defaults.
    private var fromBoard: some View {
        Group {
            DerivedField(title: "Scale length", value: String(format: "%.2f mm (%.2f in)", board.scaleLength, board.scaleLength / 25.4),
                         source: "Fretboard Defaults → Scale length")
            DerivedField(title: "Frets", value: "\(board.fretCount)", source: "Fretboard Defaults → Frets")
            DerivedField(title: "Width at nut", value: String(format: "%.2f mm", board.nutWidth),
                         source: "The neck follows the board's outline: Fretboard Defaults → Nut width")
            DerivedField(title: "Width at last fret", value: String(format: "%.2f mm", board.lastFretWidth),
                         source: "The neck follows the board's outline: Fretboard Defaults → Width at last fret")
            DerivedField(title: "Fretboard thickness", value: String(format: "%.2f mm", board.thickness),
                         source: "Depths “with board” include it: Fretboard Defaults → Thickness")
            DerivedField(title: "Neck face length", value: String(format: "%.1f mm", layout.xEnd),
                         source: "The length of the board on top of it")
            DerivedField(title: "Nut", value: board.fenderNut ? "Fender (10 mm past 0 fret)" : "Gibson (at the board end)",
                         source: "Fretboard Defaults → Fender-style nut")
            DerivedField(title: "Board spoke-wheel cutout", value: board.hasSpokeWheelTrussRod
                         ? String(format: "%.1f wide × %.1f mm", board.cutoutWidth, board.cutoutDepth) : "None",
                         source: "Fretboard Defaults → Truss rod & cutout")
            DerivedField(title: "String layout", value: String(format: "inset %.1f mm, bridge %.1f mm",
                                                                 defaults.file.project.markers.strings.nutEdgeInset,
                                                                 defaults.file.project.markers.strings.bridgeSpan),
                         source: "Fretboard Defaults → Strings & marker layout. Sets the 6-inline tuner posts")
        }
    }

    /// Worked out from the neck settings and the board.
    private var workedOut: some View {
        Group {
            DerivedField(title: "Flat heel length", value: String(format: "%.1f mm", NeckModel.heelFlatEnd(board: layout, neck: neck)),
                         source: "Halfway between the \(ordinal(neck.bodyJoinFret - 1)) and \(ordinal(neck.bodyJoinFret)) frets")
            DerivedField(title: "Neck only at 1st / 12th", value: String(format: "%.1f / %.1f mm",
                                                                       neck.depthFirstFret - board.thickness, neck.depthTwelfthFret - board.thickness),
                         source: "The depths with board, less the board")
            DerivedField(title: "Tuner holes", value: "6 mm", source: "Fixed: 6 mm posts and a 6 mm end mill")
            DerivedField(title: "6-inline tuner posts", value: "From the strings",
                         source: "Set across so each string runs straight through the nut")
            if neck.trussRod != .none {
                DerivedField(title: "Rod length used", value: String(format: "%.0f mm", neck.rodLength(scale: board.scaleLength)),
                             source: neck.trussRodLength > 0 ? "As set" : "By scale: 440 mm for 25.5\", 420 mm for 24.75\"")
            }
            if neck.trussRod == .spokeWheel {
                DerivedField(title: "Wheel recess into the end", value: String(format: "%.1f mm", layout.notchDepth),
                             source: "Matches the board's cutout depth")
                DerivedField(title: "Wheel recess width", value: String(format: "%.1f mm", max(board.cutoutWidth, neck.wheelDiameter + 1)),
                             source: "The board's cutout, or the wheel plus 1 mm if wider")
                DerivedField(title: "Wheel recess needs", value: String(format: "%.1f mm down", neck.wheelDepthNeeded),
                             source: "For the wheel on the rod's centre line, plus 1 mm")
            }
        }
    }

    // MARK: Building blocks

    private func card<C: View>(_ title: String, derived: Bool = false, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if derived { Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Theme.haze) }
                SectionLabel(title, size: 15)
            }
            if derived {
                Text("Not editable here").font(Theme.caption(9.5)).tracking(0.8).foregroundStyle(Theme.haze.opacity(0.8))
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .gmCard()
        .overlay(derived ? RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.haze.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) : nil)
    }

    private func note(_ s: String) -> some View {
        Text(s).font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
    }

    private func num(_ title: String, _ kp: KP<Double>, _ unit: String = "mm") -> some View {
        NumberField(title: title, value: Binding(get: { defaults.file.project.neck[keyPath: kp] },
                                                 set: { defaults.file.project.neck[keyPath: kp] = $0 }), unit: unit)
    }

    private func flag(_ title: String, _ kp: KP<Bool>) -> some View {
        LampCheck(text: title, on: Binding(get: { defaults.file.project.neck[keyPath: kp] },
                                           set: { defaults.file.project.neck[keyPath: kp] = $0 }))
    }
}

/// A value that can't be edited: locked, in blue on a dashed well, with where it comes from underneath.
struct DerivedField: View {
    let title: String
    let value: String
    let source: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image(systemName: "lock.fill").font(.system(size: 8)).foregroundStyle(Theme.haze.opacity(0.8))
                FieldCaption(title)
                Spacer(minLength: 4)
                Text(value)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.haze)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Theme.haze.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.haze.opacity(0.5), style: StrokeStyle(lineWidth: 0.75, dash: [3, 2])))
            }
            Text(source).font(.system(size: 9.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 16)
        }
        .help("Not editable here. \(source).")
        .accessibilityElement(children: .combine)
        .accessibilityHint("Read only")
    }
}

/// "Straight past the nut": automatic (5 mm for a Les Paul style nut on the neck, 0 for a Fender nut in a slot in
/// the board) until typed over; AUTO goes back to automatic.
struct NutLedgeField: View {
    @Binding var override: Double?
    let fenderNut: Bool

    private var auto: Double { fenderNut ? 0 : NeckParameters.gibsonNutLedge }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            NumberField(title: "Straight past the nut",
                        value: Binding(get: { override ?? auto }, set: { override = $0 }))
            HStack(alignment: .top, spacing: 8) {
                Text(override == nil
                     ? (fenderNut ? "Automatic: 0 mm, as the Fender-style nut sits in a slot in the board."
                                  : String(format: "Automatic: %.0f mm, room for a Les Paul style nut on the neck. 0 with a Fender-style nut slot (Fretboard Designer).", NeckParameters.gibsonNutLedge))
                     : String(format: "Set by hand. Automatic would be %.0f mm.", auto))
                    .font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if override != nil {
                    LatchButton(title: "AUTO", on: false, height: 20) { override = nil }.frame(width: 54)
                }
            }
        }
    }
}
