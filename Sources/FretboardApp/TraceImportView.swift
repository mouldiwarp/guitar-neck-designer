import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FretboardKit

/// One drawing of a section, read and fitted.
struct TracedSection: Identifiable {
    enum Top: String, CaseIterable { case boardTop = "BOARD TOP", gluingFace = "NECK FACE", curveOnly = "BACK ONLY" }
    let id = UUID()
    var name: String
    var lines: [[SIMD2<Double>]]
    /// mm per drawing unit, if the drawing is to scale (vector files); nil for pictures.
    var mmPerUnit: Double?
    var fret: Double
    var bassOnRight = true
    var flipped = false
    var useDrawingScale: Bool
    var top: Top = .boardTop
    var fit: ProfileTrace.Fit?
    var error: String?

    mutating func refit() {
        let l = flipped ? lines.map { $0.map { SIMD2($0.x, -$0.y) } } : lines
        do { fit = try ProfileTrace.fit(l, fret: fret, bassOnRight: bassOnRight); error = nil }
        catch { fit = nil; self.error = String(describing: error) }
    }

    /// mm per drawing unit: the drawing's own, or the board's width at this fret over the drawing's width.
    func scale(boardWidth: Double) -> Double? {
        guard let f = fit else { return nil }
        if useDrawingScale, let s = mmPerUnit { return s }
        return boardWidth / f.width
    }

    /// Depth with the board on the centre line, and the shoulder below the gluing face, in mm.
    func depths(boardWidth: Double, boardCentre t: Double, boardEdge te: Double, shoulder: Double) -> (Double, Double)? {
        guard let f = fit, let k = scale(boardWidth: boardWidth) else { return nil }
        switch top {
        case .boardTop: return (f.centreDepth * k, max(0.5, f.shoulderDepth * k - te))
        case .gluingFace: return (f.centreDepth * k + t, max(0.5, f.shoulderDepth * k))
        case .curveOnly: return (t + shoulder + (f.centreDepth - f.shoulderDepth) * k, shoulder)
        }
    }
}

/// Reads drawings of the neck's section at known frets and turns them into a curves carve.
struct TraceImportSheet: View {
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController
    @Environment(\.dismiss) private var dismiss
    @State private var sections: [TracedSection] = []
    @State private var useDepths = true
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel("Import traced neck profile", size: 13)
            Text("Add a drawing of the neck's cross-section for each fret you have one for: a picture (scan, photo of a contour-gauge trace, PDF), an SVG or DXF from CAD, or a CSV of measured points (x, z in mm). Draw it as seen from the headstock, board on top. Two or three frets (say the 1st, 5th and 12th) are plenty; the carve is blended between them.")
                .font(.system(size: 11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach($sections) { $s in row($s) }
                    if sections.isEmpty {
                        Text("No drawings yet.").font(Theme.heading(11)).foregroundStyle(Theme.dim).padding(30)
                    }
                }
            }
            .frame(minHeight: 280)
            if let message { Text(message).font(Theme.heading(10.5)).foregroundStyle(Theme.warn) }
            HStack(spacing: 10) {
                BigLampButton(title: "ADD DRAWING…", systemImage: "plus", enabled: true) { add() }
                LampCheck(text: "Set the neck depths from the drawings", on: $useDepths)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                BigLampButton(title: "USE THIS CARVE", systemImage: "checkmark",
                              enabled: !sections.isEmpty && sections.allSatisfy { $0.fit != nil }) { apply() }
            }
        }
        .padding(18)
        .frame(width: 760, height: 620)
        .background(Theme.panel)
    }

    private func boardWidth(_ fret: Double) -> Double {
        let L = store.params.scaleLength, x = store.layout.xNut - (L - L / pow(2, fret / 12))
        return 2 * store.layout.outlineHalfWidth(at: x)
    }

    private func boardEdge(_ fret: Double) -> Double {
        let L = store.params.scaleLength, x = store.layout.xNut - (L - L / pow(2, fret / 12))
        return store.layout.topZ(x: x, y: store.layout.outlineHalfWidth(at: x))
    }

    @ViewBuilder private func row(_ s: Binding<TracedSection>) -> some View {
        let v = s.wrappedValue
        HStack(alignment: .top, spacing: 12) {
            TracePreview(section: v).frame(width: 240, height: 150)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(v.name).font(Theme.heading(11.5)).foregroundStyle(Theme.text).lineLimit(1)
                    Spacer()
                    Button { sections.removeAll { $0.id == v.id } } label: { Image(systemName: "trash") }.buttonStyle(.plain)
                        .foregroundStyle(Theme.dim)
                }
                NumberField(title: "At fret", value: Binding(get: { v.fret }, set: { s.wrappedValue.fret = max(0, min(30, $0)); s.wrappedValue.refit() }), unit: "")
                HStack(spacing: 4) {
                    FieldCaption("Top of drawing").frame(width: 100, alignment: .leading)
                    ForEach(TracedSection.Top.allCases, id: \.self) { t in
                        LatchButton(title: t.rawValue, on: v.top == t) { s.wrappedValue.top = t }
                    }
                }
                HStack(spacing: 14) {
                    LampCheck(text: "Upside down", on: Binding(get: { v.flipped }, set: { s.wrappedValue.flipped = $0; s.wrappedValue.refit() }))
                    LampCheck(text: "Bass on the left", on: Binding(get: { !v.bassOnRight }, set: { s.wrappedValue.bassOnRight = !$0; s.wrappedValue.refit() }))
                    if v.mmPerUnit != nil {
                        LampCheck(text: "Drawing is to scale", on: s.useDrawingScale)
                    }
                }
                if let e = v.error {
                    Text(e).font(Theme.heading(10.5)).foregroundStyle(Theme.danger)
                } else if let f = v.fit, let k = v.scale(boardWidth: boardWidth(v.fret)),
                          let d = v.depths(boardWidth: boardWidth(v.fret), boardCentre: store.params.thickness,
                                           boardEdge: boardEdge(v.fret), shoulder: project.neck.shoulder) {
                    let w = f.width * k, bw = boardWidth(v.fret)
                    Text(String(format: "Width %.1f mm (board here %.1f) · depth with board %.1f mm (%.3f\") · shoulder %.1f mm", w, bw, d.0, d.0 / 25.4, d.1))
                        .font(Theme.heading(10.5)).foregroundStyle(abs(w - bw) > 1.5 ? Theme.warn : Theme.amber)
                    if abs(w - bw) > 1.5 {
                        Text("The drawing is not the board's width here: its shape is stretched to fit.")
                            .font(.system(size: 10)).foregroundStyle(Theme.warn)
                    }
                }
            }
        }
        .padding(10)
        .gmCard()
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image, .pdf, .svg, UTType(filenameExtension: "dxf") ?? .data,
                                     .commaSeparatedText, .plainText]
        panel.message = "Pick drawings of the neck's section (one fret each)."
        guard panel.runModal() == .OK else { return }
        let used = sections.map(\.fret)
        for url in panel.urls {
            var s = load(url)
            // Guess the fret from the file name ("fret5", "12th", "f1"...), else the next of 1, 5, 12.
            let name = url.deletingPathExtension().lastPathComponent.lowercased()
            if let r = name.range(of: #"\d+(\.\d+)?"#, options: .regularExpression), let f = Double(name[r]), f <= 30 { s.fret = f }
            else { s.fret = [1.0, 5, 12, 7, 3, 9].first { f in !(used + sections.map(\.fret)).contains(f) } ?? 12 }
            s.refit()
            if let f = s.fit, !f.wholeSection { s.top = .curveOnly }
            sections.append(s)
        }
        sections.sort { $0.fret < $1.fret }
    }

    private func load(_ url: URL) -> TracedSection {
        let ext = url.pathExtension.lowercased()
        var s = TracedSection(name: url.lastPathComponent, lines: [], mmPerUnit: nil, fret: 1, useDrawingScale: false)
        if ext == "svg", let text = try? String(contentsOf: url, encoding: .utf8) {
            let r = ProfileTrace.parseSVG(text)
            s.lines = r.lines; s.mmPerUnit = r.mmPerUnit; s.useDrawingScale = true
        } else if ext == "dxf", let text = try? String(contentsOf: url, encoding: .isoLatin1) {
            s.lines = ProfileTrace.parseDXF(text); s.mmPerUnit = 1; s.useDrawingScale = true
        } else if ["csv", "txt", "tsv"].contains(ext), let text = try? String(contentsOf: url, encoding: .utf8) {
            s.lines = ProfileTrace.parseCSV(text); s.mmPerUnit = 1; s.useDrawingScale = true
        } else if let pts = Self.imagePoints(url) {
            s.lines = [pts]
        } else {
            s.error = "Could not read this file."
        }
        return s
    }

    /// Dark pixels of a picture, the largest connected patch, as points (y up).
    static func imagePoints(_ url: URL) -> [SIMD2<Double>]? {
        guard let img = NSImage(contentsOf: url) else { return nil }
        var rect = CGRect(origin: .zero, size: img.size)
        guard let cg = img.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        let k = min(1, 1000 / Double(max(cg.width, cg.height)))
        let w = max(1, Int(Double(cg.width) * k)), h = max(1, Int(Double(cg.height) * k))
        var grey = [UInt8](repeating: 255, count: w * h)
        guard let ctx = CGContext(data: &grey, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let level = ProfileTrace.otsu(grey)
        var mask = grey.map { $0 < level }
        // Light drawing on a dark background: swap.
        if mask.filter({ $0 }).count > mask.count / 2 { mask = mask.map { !$0 } }
        let pts = ProfileTrace.points(mask: mask, width: w, height: h)
        return pts.count > 20 ? pts : nil
    }

    private func apply() {
        let fits = sections.compactMap { s in s.fit.map { (s, $0) } }
        guard !fits.isEmpty else { return }
        var n = project.neck
        n.profile = .curves
        n.carveStations = fits.map(\.1.station)
        n.carveFullness = 0
        n.carveName = "Traced at fret " + fits.map { String(format: "%g", $0.0.fret) }.joined(separator: ", ")
        if useDepths {
            let ds = fits.compactMap { s, _ in
                s.depths(boardWidth: boardWidth(s.fret), boardCentre: store.params.thickness,
                         boardEdge: boardEdge(s.fret), shoulder: n.shoulder).map { (s.fret, $0.0, $0.1) }
            }
            if !ds.isEmpty {
                let L = store.params.scaleLength, xn = store.layout.xNut
                let d = ProfileTrace.depths(at: ds.map { ($0.0, $0.1) }, x: { xn - (L - L / pow(2, $0 / 12)) },
                                            currentTaper: n.depthTwelfthFret - n.depthFirstFret)
                n.depthFirstFret = (d.first * 100).rounded() / 100
                n.depthTwelfthFret = (d.twelfth * 100).rounded() / 100
                let measured = zip(sections, ds).filter { $0.0.top != .curveOnly }.map { $0.1.2 }
                if !measured.isEmpty { n.shoulder = ((measured.reduce(0, +) / Double(measured.count)) * 10).rounded() / 10 }
            }
        }
        project.neck = n
        dismiss()
    }
}

/// The drawing as read, with the back line the fit found over it.
struct TracePreview: View {
    let section: TracedSection

    var body: some View {
        Canvas { ctx, size in
            let lines = section.flipped ? section.lines.map { $0.map { SIMD2($0.x, -$0.y) } } : section.lines
            let all = lines.flatMap { $0 }
            guard let f0 = all.first else { return }
            var lo = f0, hi = f0
            for q in all { lo = SIMD2(min(lo.x, q.x), min(lo.y, q.y)); hi = SIMD2(max(hi.x, q.x), max(hi.y, q.y)) }
            let w = max(1e-9, hi.x - lo.x), h = max(1e-9, hi.y - lo.y)
            let k = min((size.width - 16) / w, (size.height - 16) / h)
            let ox = (size.width - w * k) / 2, oy = (size.height - h * k) / 2
            func pt(_ p: SIMD2<Double>) -> CGPoint { CGPoint(x: ox + (p.x - lo.x) * k, y: oy + (hi.y - p.y) * k) }
            let many = all.count > 4000
            if many {
                // A picture: a dot per few pixels.
                var p = Path()
                for (i, q) in all.enumerated() where i % 3 == 0 { p.addRect(CGRect(origin: pt(q), size: CGSize(width: 1, height: 1))) }
                ctx.fill(p, with: .color(Theme.steel.opacity(0.6)))
            } else {
                for l in lines {
                    var p = Path()
                    if let f = l.first { p.move(to: pt(f)); for q in l.dropFirst() { p.addLine(to: pt(q)) } }
                    ctx.stroke(p, with: .color(Theme.steel), lineWidth: 1)
                }
            }
            if let fit = section.fit {
                var p = Path()
                for (i, b) in fit.back.enumerated() {
                    let x = lo.x + (b.x + 1) / 2 * w, z = hi.y - b.y * w
                    let q = pt(SIMD2(section.bassOnRight ? x : lo.x + hi.x - x, z))
                    if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
                ctx.stroke(p, with: .color(Theme.gold), lineWidth: 2)
            }
        }
        .background(Theme.track)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
