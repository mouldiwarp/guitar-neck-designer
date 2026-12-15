import SwiftUI
import SceneKit
import UniformTypeIdentifiers
import simd
import FretboardKit

/// Builds the neck from the board and the neck settings, off the main thread and debounced.
@MainActor
final class NeckStore: ObservableObject {
    @Published private(set) var mesh: IndexedMesh?
    @Published private(set) var errors: [String] = []
    @Published private(set) var warnings: [String] = []
    @Published private(set) var building = false
    /// Increments each time a new mesh is applied, so the viewer knows to rebuild.
    @Published private(set) var version = 0
    private var task: Task<Void, Never>?
    private var lastKey: (FretboardParameters, NeckParameters)?

    func update(board: FretboardParameters, boardErrors: [String], neck: NeckParameters) {
        if let k = lastKey, k.0 == board, k.1 == neck, mesh != nil || !errors.isEmpty { return }
        lastKey = (board, neck)
        task?.cancel()
        guard boardErrors.isEmpty else {
            errors = ["Fix the fretboard in the Designer tab first."]
            return
        }
        let probs = neck.problems(board: board)
        errors = probs
        guard probs.isEmpty else { return }
        building = true
        task = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            let result = await Task.detached(priority: .userInitiated) { () -> Result<(IndexedMesh, [String]), Error> in
                Result { try NeckModel.build(board: FretboardLayout(board), neck: neck) }
            }.value
            if Task.isCancelled { return }
            building = false
            switch result {
            case .success(let (m, w)):
                mesh = m; warnings = w; errors = []
                version += 1
            case .failure(let e):
                errors = [String(describing: e)]
            }
        }
    }

    func exportSTL(name: String) {
        guard let mesh, errors.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "stl") ?? .data]
        panel.nameFieldStringValue = name
        panel.message = "The neck in the fretboard's coordinates: x from the heel end of the board, its gluing face at z = 0."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try STLWriter.binary(mesh).write(to: url) } catch { NSAlert(error: error).runModal() }
    }
}

// MARK: - Tab

/// The Neck tab: settings, a 3D view of the neck with the board on it, and STL export.
struct NeckView: View {
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController
    @EnvironmentObject var neckStore: NeckStore
    @State private var preset: ViewPreset = .iso
    @State private var presetToken = 0
    @State private var showBoard = true
    @AppStorage("neckShowSection") private var showSection = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                NeckSetupPanel().frame(width: 330)
                NeckViewer(neck: neckStore.mesh, board: showBoard ? store.mesh : nil,
                           version: neckStore.version &* 31 &+ store.meshVersion &* 7 &+ (showBoard ? 1 : 0),
                           xEnd: store.layout.xEnd, preset: preset, presetToken: presetToken)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .padding(1)
                    .gmCard()
                    .overlay(alignment: .topTrailing) {
                        if neckStore.building {
                            Text("BUILDING…").font(Theme.caption(10)).tracking(1).foregroundStyle(Theme.amber).padding(10)
                        }
                    }
                if showSection {
                    NeckSectionPane().frame(width: 380).gmCard()
                }
            }
            .padding(10)
            HStack(spacing: 14) {
                HStack(spacing: 4) {
                    ForEach(ViewPreset.allCases) { p in
                        LatchButton(title: p.title.uppercased(), on: p == preset) { preset = p; presetToken += 1 }.frame(width: 66)
                    }
                }
                Rectangle().fill(Theme.gold.opacity(0.25)).frame(width: 1, height: 20)
                LatchButton(title: "BOARD", on: showBoard, tint: Theme.haze) { showBoard.toggle() }.frame(width: 62)
                LatchButton(title: "SECTION", on: showSection, tint: Theme.haze) { showSection.toggle() }.frame(width: 72)
                Spacer()
                Text("Drag to orbit · ⌘ + scroll or pinch to zoom").font(Theme.heading(10.5)).foregroundStyle(Theme.dim)
                BigLampButton(title: "EXPORT NECK STL", systemImage: "square.and.arrow.up",
                              enabled: neckStore.mesh != nil && neckStore.errors.isEmpty) {
                    neckStore.exportSTL(name: String(format: "neck_%@_%.0fmm.stl",
                                                     project.neck.headstockAngled ? String(format: "%.0fdeg", project.neck.headstockAngle) : "flat",
                                                     store.params.scaleLength))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(Theme.obsidian.opacity(0.88))
            .overlay(alignment: .top) { Rectangle().fill(Theme.gold.opacity(0.4)).frame(height: 1) }
        }
        .onAppear { rebuild() }
        .onChange(of: project.neck) { _ in rebuild() }
        .onChange(of: store.meshVersion) { _ in rebuild() }
        .onChange(of: store.errors) { _ in rebuild() }
    }

    private func rebuild() {
        neckStore.update(board: store.params, boardErrors: store.errors, neck: project.neck)
    }
}

struct NeckStatus: View {
    @EnvironmentObject var neckStore: NeckStore

    var body: some View {
        let ok = neckStore.errors.isEmpty && neckStore.mesh != nil
        HStack(spacing: 10) {
            LedDot(on: true, color: ok ? (neckStore.warnings.isEmpty ? Theme.ok : Theme.warn) : Theme.danger)
            Text(ok ? (neckStore.warnings.isEmpty ? "NECK VALID" : "NECK · SEE NOTES") : "CHECK NECK")
                .font(Theme.caption(10.5)).tracking(1)
                .foregroundStyle(ok ? Theme.text.opacity(0.85) : Theme.danger)
            if let m = neckStore.mesh {
                LedReadout(text: String(format: "%.0f cm³", m.volume / 1000), color: Theme.haze)
            }
        }
    }
}

// MARK: - Settings

struct NeckSetupPanel: View {
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController
    @EnvironmentObject var neckStore: NeckStore

    @State private var showTrace = false

    private var templateMenu: some View {
        HStack {
            FieldCaption("Start from")
            Spacer()
            Menu {
                ForEach(CarveTemplate.families, id: \.self) { f in
                    Section(f) {
                        ForEach(CarveTemplate.library.filter { $0.family == f }) { t in
                            Button(String(format: "%@  ·  %.1f / %.1f mm", t.name, t.depthFirst, t.depthTwelfth)) { t.apply(to: &project.neck) }
                        }
                    }
                }
                Divider()
                Button("Import traced sections…") { showTrace = true }
            } label: {
                HStack(spacing: 4) {
                    Text("NECK TEMPLATES").font(Theme.caption(10.5)).tracking(0.8).foregroundStyle(Theme.amber)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8)).foregroundStyle(Theme.gold)
                }
                .padding(.horizontal, 8).padding(.vertical, 3).contentShape(Rectangle()).gmWell()
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
        .sheet(isPresented: $showTrace) { TraceImportSheet().environmentObject(store).environmentObject(project) }
    }

    private var shapes: [HeadstockShape] { HeadstockLibrary.all(board: store.layout, neck: project.neck) }

    private func isDepth(_ extra: Double) -> Bool {
        let t = store.params.thickness, g = NeckParameters.gm4Depths
        return abs(project.neck.depthFirstFret - (t + g.first + extra)) < 0.01
            && abs(project.neck.depthTwelfthFret - (t + g.twelfth + extra)) < 0.01
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel("Carve")
                NumberField(title: "Depth at 1st fret (with board)", value: $project.neck.depthFirstFret)
                NumberField(title: "Depth at 12th fret (with board)", value: $project.neck.depthTwelfthFret)
                HStack(spacing: 4) {
                    ForEach(NeckParameters.CarveProfile.allCases, id: \.self) { c in
                        LatchButton(title: c == .round ? "ROUND" : c == .gm4 ? "GM4" : "TEMPLATE / TRACED",
                                    on: project.neck.profile == c) {
                            if c == .curves && project.neck.carveStations.isEmpty, let t = CarveTemplate.library.first {
                                t.apply(to: &project.neck)
                            } else { project.neck.profile = c }
                        }
                    }
                }
                templateMenu
                if project.neck.profile == .curves {
                    HStack {
                        FieldCaption("Carve")
                        Spacer()
                        Text(project.neck.carveName.isEmpty ? "Custom" : project.neck.carveName)
                            .font(Theme.caption(10.5)).foregroundStyle(Theme.amber).lineLimit(1)
                    }
                    if let t = CarveTemplate.library.first(where: { "\($0.family) · \($0.name)" == project.neck.carveName }) {
                        Text(t.note).font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                    } else if !project.neck.carveStations.isEmpty {
                        Text("Sections at fret " + project.neck.carveStations.map { String(format: "%g", $0.fret) }.joined(separator: ", ") + ", blended between.")
                            .font(.system(size: 10)).foregroundStyle(Theme.dim)
                    }
                    NumberField(title: "Fullness (0 = as drawn)", value: $project.neck.carveFullness, unit: "")
                    Text("Fullness: + fuller toward a U, − slimmer toward a V. The depths above set the size; the shape keeps.")
                        .font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                    Button { showTrace = true } label: {
                        Label("Import traced sections…", systemImage: "scribble.variable").font(Theme.heading(11))
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.gold)
                } else if project.neck.profile == .round {
                    NumberField(title: "Shape at 1st fret", value: $project.neck.shapeFirstFret, unit: "")
                    NumberField(title: "Shape at 12th fret", value: $project.neck.shapeTwelfthFret, unit: "")
                    Text("Shape: 1.5 V · 2 C (oval) · 2.5 full C · 3.5+ U (chunky)")
                        .font(.system(size: 10)).foregroundStyle(Theme.dim)
                } else {
                    NumberField(title: "Fullness (0 = GM4)", value: $project.neck.gm4Fullness, unit: "")
                    HStack(spacing: 4) {
                        ForEach([("GM4 DEPTHS", 0.0), ("GM8 DEPTHS", 1.0)], id: \.0) { name, extra in
                            LatchButton(title: name, on: isDepth(extra)) {
                                let t = store.params.thickness, g = NeckParameters.gm4Depths
                                project.neck.depthFirstFret = ((t + g.first + extra) * 100).rounded() / 100
                                project.neck.depthTwelfthFret = ((t + g.twelfth + extra) * 100).rounded() / 100
                            }
                        }
                    }
                    Text("GM4 shape, at the depths above. Fullness: + fuller toward square, − slimmer toward a V. GM4 is 16.05 / 16.9 mm without the board at the 1st / 12th fret; the GM8 Horizon is 1 mm deeper.")
                        .font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                }
                NumberField(title: "Bass side extra depth", value: $project.neck.asymmetry)
                NumberField(title: "Shoulder under board edge", value: $project.neck.shoulder)

                SectionLabel("Heel").padding(.top, 4)
                NumberField(title: "Heel length", value: $project.neck.heelLength)
                NumberField(title: "Heel depth (with board)", value: $project.neck.heelDepth)
                NumberField(title: "Heel curve length", value: $project.neck.heelTransition)

                SectionLabel("Headstock").padding(.top, 4)
                HStack {
                    FieldCaption("Shape")
                    Spacer()
                    Menu {
                        ForEach(shapes) { s in Button(s.name) { project.neck.headstock = s.id } }
                    } label: {
                        HStack(spacing: 6) {
                            Text(shapes.first { $0.id == project.neck.headstock }?.name ?? "Missing")
                                .font(Theme.caption(10.5)).foregroundStyle(Theme.amber)
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 8)).foregroundStyle(Theme.gold)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 3).contentShape(Rectangle()).gmWell()
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                }
                HStack(spacing: 4) {
                    LatchButton(title: "FLAT", on: !project.neck.headstockAngled) { project.neck.headstockAngled = false }
                    LatchButton(title: "ANGLED", on: project.neck.headstockAngled) { project.neck.headstockAngled = true }
                }
                if project.neck.headstockAngled {
                    NumberField(title: "Angle", value: $project.neck.headstockAngle, unit: "°")
                }
                NumberField(title: "Thickness", value: $project.neck.headstockThickness)
                if !project.neck.headstockAngled {
                    NumberField(title: "Face below neck face", value: $project.neck.headstockDrop)
                    if project.neck.headstockDrop > 0 {
                        NumberField(title: "Step-down curve radius", value: $project.neck.headstockDropRadius)
                    }
                    Text("Fender style: the face curves down from the nut end of the board to the headstock face. 9 mm on a 39 mm radius matches the Pedro Bexiga neck.")
                        .font(.system(size: 10)).foregroundStyle(Theme.dim)
                    NumberField(title: "Back curve starts (nut → 1st fret)", value: $project.neck.headstockBackBlend, unit: "%")
                    Text("The back curves down to the headstock's back between the 1st fret and the nut, keeping the neck's rounded section, so it never gets thinner. 100%: from the 1st fret, most gradual.")
                        .font(.system(size: 10)).foregroundStyle(Theme.dim)
                    NumberField(title: "Tuner hole diameter", value: $project.neck.tunerHoleDiameter)
                } else {
                    NumberField(title: "Volute", value: $project.neck.voluteHeight)
                    NumberField(title: "Tuner mark bit", value: $project.neck.tunerMarkDiameter)
                    NumberField(title: "Tuner mark depth", value: $project.neck.tunerMarkDepth)
                    Text("A shallow hole at each tuner centre, to start the drill square to the face. Depth 0 turns them off.")
                        .font(.system(size: 10)).foregroundStyle(Theme.dim)
                }
                if project.neck.headstockAngled {
                    NumberField(title: "Neck to headstock curve", value: $project.neck.headstockTransition)
                }
                NumberField(title: "Straight past the nut", value: $project.neck.nutLedge)
                NumberField(title: "Move along", value: $project.neck.headstockOffset)
                NumberField(title: "Move across", value: $project.neck.headstockShift)
                NumberField(title: "Turn", value: $project.neck.headstockRotation, unit: "°")
                LampCheck(text: "Mirror (left-handed)", on: $project.neck.headstockMirrored)

                SectionLabel("Truss rod").padding(.top, 4)
                HStack(spacing: 4) {
                    ForEach(NeckParameters.TrussRod.allCases, id: \.self) { r in
                        LatchButton(title: r == .none ? "NONE" : r == .spokeWheel ? "SPOKE WHEEL" : "HEADSTOCK",
                                    on: project.neck.trussRod == r) { project.neck.trussRod = r }
                    }
                }
                if project.neck.trussRod != .none {
                    NumberField(title: "Channel width", value: $project.neck.trussRodWidth)
                    NumberField(title: "Channel depth", value: $project.neck.trussRodDepth)
                    NumberField(title: "Rod length (0 = by scale)", value: $project.neck.trussRodLength)
                    Text(String(format: "Rod used: %.0f mm. With 0, a 25.5\" scale gets 440 mm and 24.75\" gets 420 mm.",
                                project.neck.rodLength(scale: store.params.scaleLength)))
                        .font(.system(size: 10)).foregroundStyle(Theme.dim)
                    NumberField(title: "Adjuster end width", value: $project.neck.adjusterWidth)
                    NumberField(title: "Adjuster end depth", value: $project.neck.adjusterDepth)
                    NumberField(title: "Adjuster end length", value: $project.neck.adjusterLength)
                }
                if project.neck.trussRod == .spokeWheel {
                    NumberField(title: "Wheel diameter", value: $project.neck.wheelDiameter)
                    NumberField(title: "Wheel recess depth (down)", value: $project.neck.wheelDepth)
                    Text(String(format: "The recess goes %.1f mm into the end, like the board's cutout, and is %.1f mm wide (the cutout, or wider for the wheel: the board hides it). A %.0f mm wheel needs it at least %.1f mm down; at %.0f mm or more it goes right through the heel.",
                                store.layout.notchDepth, max(store.params.cutoutWidth, project.neck.wheelDiameter + 1),
                                project.neck.wheelDiameter, project.neck.wheelDepthNeeded, project.neck.heelDepth - store.params.thickness))
                        .font(.system(size: 10)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                    if !store.params.hasSpokeWheelTrussRod {
                        Text("The board has no spoke-wheel cutout: turn it on in the Designer tab.")
                            .font(.system(size: 10)).foregroundStyle(Theme.warn)
                    }
                }
                if project.neck.trussRod == .headstockAccess {
                    NumberField(title: "Access slot width", value: $project.neck.accessWidth)
                    NumberField(title: "Access slot past nut", value: $project.neck.accessLength)
                }

                SectionLabel("Carbon fibre").padding(.top, 4)
                LampStepper(title: "Slots", value: $project.neck.carbonSlots, range: 0...2)
                if project.neck.carbonSlots > 0 {
                    NumberField(title: "Slot width", value: $project.neck.carbonWidth)
                    NumberField(title: "Slot depth", value: $project.neck.carbonDepth)
                    if project.neck.carbonSlots == 2 { NumberField(title: "Spacing (centres)", value: $project.neck.carbonSpacing) }
                    NumberField(title: "Stop short of each end", value: $project.neck.carbonEndGap)
                }

                notes(neckStore.errors, color: Theme.danger)
                notes(neckStore.warnings, color: Theme.warn)
            }
            .padding(14)
        }
        .gmCard()
    }

    @ViewBuilder private func notes(_ items: [String], color: Color) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(items, id: \.self) { s in
                    HStack(alignment: .top, spacing: 6) {
                        LedDot(on: true, color: color, size: 6).padding(.top, 3)
                        Text(s).font(Theme.heading(10.5)).foregroundStyle(color)
                    }
                }
            }
            .padding(.top, 4)
        }
    }
}

// MARK: - Viewer

/// The neck (and the board on it) in SceneKit, same frame and camera handling as the Designer's viewer.
struct NeckViewer: NSViewRepresentable {
    let neck: IndexedMesh?
    let board: IndexedMesh?
    let version: Int
    let xEnd: Double
    let preset: ViewPreset
    let presetToken: Int

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SCNView {
        let view = ZoomSCNView()
        let scene = SCNScene()
        view.scene = scene
        view.backgroundColor = NSColor(srgbRed: 0x0A / 255, green: 0x0A / 255, blue: 0x0A / 255, alpha: 1)
        view.allowsCameraControl = true
        view.antialiasingMode = .multisampling4X
        let c = context.coordinator
        scene.rootNode.addChildNode(c.modelNode)
        c.modelNode.eulerAngles.x = -.pi / 2
        let cam = SCNCamera()
        cam.zNear = 1; cam.zFar = 10000; cam.fieldOfView = 35
        c.cameraNode.camera = cam
        scene.rootNode.addChildNode(c.cameraNode)
        view.pointOfView = c.cameraNode
        for (angles, intensity) in [(SCNVector3(-0.9, 0.5, 0), 1000.0), (SCNVector3(-0.4, -2.4, 0), 450), (SCNVector3(0.9, 0.3, 0), 300)] {
            let n = SCNNode(); n.light = SCNLight(); n.light!.type = .directional; n.light!.intensity = intensity
            n.eulerAngles = angles; scene.rootNode.addChildNode(n)
        }
        let amb = SCNNode(); amb.light = SCNLight(); amb.light!.type = .ambient; amb.light!.intensity = 300
        scene.rootNode.addChildNode(amb)
        c.view = view
        view.onResize = { [weak c] in c?.frame(preset: c?.lastPreset ?? .iso) }
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        let c = context.coordinator
        c.xEnd = xEnd
        if c.builtVersion != version {
            c.builtVersion = version
            c.neckNode.geometry = neck.map { Coordinator.geometry($0, color: NSColor(calibratedRed: 0.86, green: 0.71, blue: 0.48, alpha: 1)) }
            c.boardNode.geometry = board.map { Coordinator.geometry($0, color: NSColor(calibratedRed: 0.30, green: 0.17, blue: 0.10, alpha: 1)) }
            if !c.framed, neck != nil { c.framed = true; c.frame(preset: preset) }
        }
        if c.lastPresetToken != presetToken {
            c.lastPresetToken = presetToken
            c.lastPreset = preset
            c.frame(preset: preset)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        let modelNode = SCNNode(), neckNode = SCNNode(), boardNode = SCNNode(), cameraNode = SCNNode()
        weak var view: ZoomSCNView?
        var builtVersion = -1, lastPresetToken = 0, framed = false
        var lastPreset: ViewPreset = .iso
        var xEnd = 500.0

        override init() {
            super.init()
            modelNode.addChildNode(neckNode); modelNode.addChildNode(boardNode)
        }

        /// Smooth shading on the carved back and the board's top, flat on the sides.
        static func geometry(_ mesh: IndexedMesh, color: NSColor) -> SCNGeometry {
            var smoothUp = [SIMD3<Double>](repeating: .zero, count: mesh.vertices.count)
            var smoothDown = smoothUp
            var normals: [SIMD3<Double>] = []
            normals.reserveCapacity(mesh.triangleCount)
            for i in 0..<mesh.triangleCount {
                let n = mesh.triangle(i).normal
                normals.append(n)
                let t = mesh.triangles[i]
                if n.z > 0.15 { for v in [t.x, t.y, t.z] { smoothUp[Int(v)] += n } }
                if n.z < -0.15 { for v in [t.x, t.y, t.z] { smoothDown[Int(v)] += n } }
            }
            var pos: [SCNVector3] = [], nor: [SCNVector3] = []
            pos.reserveCapacity(mesh.triangleCount * 3); nor.reserveCapacity(mesh.triangleCount * 3)
            for i in 0..<mesh.triangleCount {
                let t = mesh.triangles[i], f = normals[i]
                for v in [t.x, t.y, t.z] {
                    let p = mesh.vertices[Int(v)]
                    pos.append(SCNVector3(p.x, p.y, p.z))
                    let s = f.z > 0.15 ? smoothUp[Int(v)] : f.z < -0.15 ? smoothDown[Int(v)] : f
                    let l = simd_length(s)
                    let n = l > 0 ? s / l : f
                    nor.append(SCNVector3(n.x, n.y, n.z))
                }
            }
            let idx = (0..<Int32(pos.count)).map { $0 }
            let g = SCNGeometry(sources: [SCNGeometrySource(vertices: pos), SCNGeometrySource(normals: nor)],
                                elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
            let m = SCNMaterial()
            m.diffuse.contents = color
            m.specular.contents = NSColor(white: 0.3, alpha: 1)
            m.shininess = 0.3
            m.lightingModel = .blinn
            g.materials = [m]
            return g
        }

        func frame(preset: ViewPreset) {
            let length = xEnd + 220
            let center = SIMD3<Double>(length / 2 - 20, 0, -15)
            let dir: SIMD3<Double>, up: SIMD3<Double>
            var dist = length * 1.5
            switch preset {
            case .iso: dir = simd_normalize(SIMD3(-0.35, -0.85, 0.45)); up = SIMD3(0, 0, 1)
            case .top: dir = SIMD3(0, 0, 1); up = SIMD3(0, 1, 0)
            case .side: dir = SIMD3(0, -1, 0); up = SIMD3(0, 0, 1)
            case .heelEnd: dir = SIMD3(-1, 0, 0); up = SIMD3(0, 0, 1); dist = 260
            case .nutEnd: dir = SIMD3(1, 0, 0); up = SIMD3(0, 0, 1); dist = 260
            }
            func world(_ p: SIMD3<Double>) -> SCNVector3 { SCNVector3(p.x, p.z, -p.y) }
            let target = preset == .heelEnd ? SIMD3(0, 0, -15) : preset == .nutEnd ? SIMD3(length, 0, -15) : center
            cameraNode.position = world(target + dir * dist)
            view?.zoomTarget = world(target)
            cameraNode.look(at: world(target), up: world(up), localFront: SCNVector3(0, 0, -1))
        }
    }
}
