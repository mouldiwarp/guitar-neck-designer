import SwiftUI
import FretboardKit

/// Cross-section of the neck (and board) at a chosen fret, drawn to scale, with its depth and width; the
/// sections at the 1st and 12th frets as faint outlines, and optionally a template's back to compare.
struct NeckSectionPane: View {
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController
    @State private var fret: Double = 1
    @State private var compare: String = ""

    private var model: NeckModel? {
        let board = store.layout
        let shapes = HeadstockLibrary.all(board: board, neck: project.neck)
        guard let shape = shapes.first(where: { $0.id == project.neck.headstock }) ?? shapes.first else { return nil }
        return NeckModel(board: board, neck: project.neck, shape: shape)
    }

    private var compareModel: NeckModel? {
        guard let tpl = CarveTemplate.library.first(where: { $0.id == compare }), let m = model else { return nil }
        var n = project.neck
        tpl.apply(to: &n)
        return NeckModel(board: m.board, neck: n, shape: m.shape)
    }

    var body: some View {
        let lastFret = Double(store.params.fretCount)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionLabel("Section")
                Menu {
                    Button("None") { compare = "" }
                    ForEach(CarveTemplate.families, id: \.self) { f in
                        Section(f) {
                            ForEach(CarveTemplate.library.filter { $0.family == f }) { t in Button(t.name) { compare = t.id } }
                        }
                    }
                } label: {
                    Text(compare.isEmpty ? "COMPARE…" : "VS " + (CarveTemplate.library.first { $0.id == compare }?.name.uppercased() ?? ""))
                        .font(Theme.caption(9.5)).tracking(0.8).foregroundStyle(compare.isEmpty ? Theme.dim : Theme.haze)
                        .padding(.horizontal, 6).padding(.vertical, 2).gmWell()
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            }
            if let m = model {
                let s = m.section(fret: fret)
                SectionCanvas(section: s,
                              ghosts: [m.section(fret: 1), m.section(fret: min(12, lastFret))].filter { abs($0.fret - fret) > 0.05 },
                              compare: compareModel?.section(fret: fret),
                              frame: m.section(fret: lastFret))
                readouts(s)
            }
            HStack(spacing: 6) {
                FieldCaption("Fret")
                Slider(value: $fret, in: 0...lastFret).tint(Theme.gold)
                Text(String(format: "%.1f", fret)).font(Theme.caption(10.5)).foregroundStyle(Theme.amber).frame(width: 30)
            }
            HStack(spacing: 4) {
                ForEach([0.5, 1, 5, 7, 12, lastFret], id: \.self) { f in
                    LatchButton(title: f == 0.5 ? "NUT" : f == lastFret ? "LAST" : String(format: "%.0f", f),
                                on: abs(fret - f) < 0.01) { fret = f }
                }
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: store.params.fretCount) { n in fret = min(fret, Double(n)) }
    }

    @ViewBuilder private func readouts(_ s: NeckSection) -> some View {
        let rows: [(String, String)] = [
            ("Depth with board", String(format: "%.2f mm  (%.3f\")", s.depthWithBoard, s.depthWithBoard / 25.4)),
            ("Neck only", String(format: "%.2f mm", s.depthNeck)),
            ("Width", String(format: "%.2f mm  (%.3f\")", 2 * s.halfWidth, 2 * s.halfWidth / 25.4)),
            ("Neck at ¾ width, bass / treble", sideDepths(s)),
        ]
        VStack(alignment: .leading, spacing: 3) {
            ForEach(rows, id: \.0) { r in
                HStack {
                    FieldCaption(r.0)
                    Spacer()
                    Text(r.1).font(Theme.caption(10.5)).foregroundStyle(Theme.amber)
                }
            }
        }
    }

    private func sideDepths(_ s: NeckSection) -> String {
        guard let m = model else { return "" }
        let y = 0.75 * s.halfWidth
        return String(format: "%.2f / %.2f mm", m.depth(s.x, y), m.depth(s.x, -y))
    }
}

/// The drawing itself: treble on the left, bass on the right, as seen from the headstock looking toward the body
/// with the board on top.
struct SectionCanvas: View {
    let section: NeckSection
    let ghosts: [NeckSection]
    let compare: NeckSection?
    /// Section that sets the scale (the widest), so moving along the neck shows the taper.
    let frame: NeckSection

    var body: some View {
        let halfW = max(frame.halfWidth, section.halfWidth) + 6
        let deep = max(frame.maxDepthWithBoard, section.maxDepthWithBoard, ghosts.map(\.maxDepthWithBoard).max() ?? 0,
                       compare?.maxDepthWithBoard ?? 0) + 2
        let top = section.boardThickness + 3
        Canvas { ctx, size in
            let s = section
            let k = min(size.width / (2 * halfW), (size.height - 26) / (deep + 3))
            let ox = size.width / 2, oy = 8 + top * k
            func pt(_ p: SIMD2<Double>) -> CGPoint { CGPoint(x: ox + p.x * k, y: oy - p.y * k) }
            func path(_ ps: [SIMD2<Double>], close: Bool = true) -> Path {
                var path = Path()
                guard let f = ps.first else { return path }
                path.move(to: pt(f))
                for q in ps.dropFirst() { path.addLine(to: pt(q)) }
                if close { path.closeSubpath() }
                return path
            }
            // 5 mm grid.
            var grid = Path()
            var gy = 0.0
            while gy <= deep { grid.move(to: pt(.init(-halfW, -gy))); grid.addLine(to: pt(.init(halfW, -gy))); gy += 5 }
            var gx = 0.0
            while gx <= halfW {
                for sx in gx == 0 ? [0.0] : [gx, -gx] { grid.move(to: pt(.init(sx, top - 3))); grid.addLine(to: pt(.init(sx, -deep))) }
                gx += 5
            }
            ctx.stroke(grid, with: .color(Theme.steel.opacity(0.12)), lineWidth: 0.5)

            for g in ghosts {
                ctx.stroke(path(g.neck), with: .color(Theme.steel.opacity(0.45)),
                           style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
            }
            ctx.fill(path(s.neck), with: .color(Theme.gold.opacity(0.32)))
            ctx.stroke(path(s.neck), with: .color(Theme.gold), lineWidth: 1.2)
            ctx.fill(path(s.board), with: .color(Theme.haze.opacity(0.35)))
            ctx.stroke(path(s.board), with: .color(Theme.haze), lineWidth: 1)
            for c in s.channels {
                let r = Path(CGRect(x: ox + c.y0 * k, y: oy - c.z1 * k, width: (c.y1 - c.y0) * k, height: (c.z1 - c.z0) * k))
                ctx.fill(r, with: .color(Color.black.opacity(0.85)))
                ctx.stroke(r, with: .color(Theme.steel.opacity(0.7)), lineWidth: 0.6)
            }
            if let c = compare {
                ctx.stroke(path(Array(c.neck.dropFirst(2)), close: false), with: .color(Theme.haze), style: StrokeStyle(lineWidth: 1.4, dash: [5, 3]))
            }
            // Centre line and the depth with the board.
            var cl = Path()
            cl.move(to: pt(.init(0, top - 2))); cl.addLine(to: pt(.init(0, -deep + 1)))
            ctx.stroke(cl, with: .color(Theme.steel.opacity(0.5)), style: StrokeStyle(lineWidth: 0.6, dash: [6, 2, 1, 2]))
            let bottom = pt(.init(0, -s.depthNeck)), topPt = pt(.init(0, s.boardThickness))
            let dimX = ox + (s.halfWidth + 2) * k
            var dim = Path()
            dim.move(to: CGPoint(x: dimX, y: topPt.y)); dim.addLine(to: CGPoint(x: dimX, y: bottom.y))
            for yy in [topPt.y, bottom.y] { dim.move(to: CGPoint(x: dimX - 4, y: yy)); dim.addLine(to: CGPoint(x: dimX + 4, y: yy)) }
            ctx.stroke(dim, with: .color(Theme.amber.opacity(0.8)), lineWidth: 0.8)
            ctx.draw(Text(String(format: "%.1f", s.depthWithBoard)).font(Theme.caption(10)).foregroundColor(Theme.amber),
                     at: CGPoint(x: dimX + 4, y: (topPt.y + bottom.y) / 2), anchor: .leading)
            ctx.draw(Text(String(format: "%.1f wide", 2 * s.halfWidth)).font(Theme.caption(10)).foregroundColor(Theme.haze),
                     at: CGPoint(x: ox, y: oy - (top - 0.5) * k - 2), anchor: .bottom)
            ctx.draw(Text("TREBLE").font(Theme.caption(9)).foregroundColor(Theme.dim), at: CGPoint(x: 4, y: size.height - 4), anchor: .bottomLeading)
            ctx.draw(Text("BASS").font(Theme.caption(9)).foregroundColor(Theme.dim), at: CGPoint(x: size.width - 4, y: size.height - 4), anchor: .bottomTrailing)
            ctx.draw(Text(fretLabel(s.fret)).font(Theme.caption(10)).foregroundColor(Theme.gold),
                     at: CGPoint(x: size.width / 2, y: size.height - 4), anchor: .bottom)
        }
        .aspectRatio(2 * halfW / (deep + top + 9), contentMode: .fit)
        .background(Theme.track)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func fretLabel(_ f: Double) -> String {
        f < 0.75 ? "AT THE NUT" : String(format: abs(f - f.rounded()) < 0.05 ? "FRET %.0f" : "FRET %.1f", f)
    }
}
