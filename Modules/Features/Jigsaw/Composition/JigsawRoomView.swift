import Jigsaw
import JigsawCore
import PixelUI
import SwiftUI

struct JigsawRoomView: View {
    let session: DocumentSession
    @Bindable private var workspace: JigsawWorkspace
    private var scene: DocumentSession { session.workshop.activeEditor ?? session }
    var canInspectAssembly: Bool { scene.isJigsawAssembly }
    private var settingsShown: Bool { session.applicationRoot.jigsawSettingsShown }
    private var busy: Bool { workspace.busy || session.application.jigsawCommandBusy }

    init(session: DocumentSession) {
        self.session = session
        workspace = session.application.jigsaw
    }

    var body: some View {
        let assembly = canInspectAssembly
        let viewport = assembly ? scene : session.applicationRoot.jigsawEmptyDocument
        ZStack(alignment: .topLeading) {
            if let viewport, viewport.openingStage == nil, viewport.renderer != nil {
                ViewportHost(session: viewport).id(ObjectIdentifier(viewport))
                if assembly { JigsawAssemblyOverlay(session: viewport) }
            } else {
                Appearance.paper
            }
            if workspace.browsingMinecraftExamples {
                JigsawMinecraftExamplesView(session: session).frame(maxWidth: 760, maxHeight: 400).border(Appearance.muted).padding(8)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if workspace.project != nil { header }
                    if busy || !workspace.error.isEmpty { requestStatus }
                    if !workspace.importChoices.isEmpty {
                        structureChoices
                    } else if workspace.project != nil, settingsShown {
                        GeometryReader { geometry in
                            let height = min(440, geometry.size.height)
                            VStack(alignment: .leading, spacing: 0) {
                                HStack {
                                    Text("Generator and details").font(Appearance.note)
                                    Spacer(minLength: 0)
                                    IconActionButton(CommandIcon.cancel.symbol, title: "Close generator settings", detail: "Hide this panel · Esc") {
                                        session.applicationRoot.jigsawSettingsShown = false
                                    }
                                }.padding(8)
                                JigsawPanel(session: session, maximumHeight: max(80, height - 44))
                            }
                            .frame(width: 340).frame(maxHeight: height, alignment: .topLeading).clipped()
                            .background(Appearance.paper).border(Appearance.muted).contentShape(Rectangle())
                        }.frame(width: 340)
                    }
                    Spacer(minLength: 0)
                    if canInspectAssembly {
                        Text((scene.jigsawScene?.seed).map { "Seed \($0)" } ?? "Prepared layout")
                            .font(Appearance.note).textSelection(.enabled).padding(8).background(Appearance.paper)
                    } else if !busy, workspace.project != nil {
                        if workspace.project?.assembly == nil {
                            PanelNote(workspace.generationUnavailable ?? "Choose New variation to generate a layout.")
                                .padding(8).background(Appearance.paper)
                        } else {
                            IconActionButton("eye", title: "Show assembly", detail: "Prepare the saved layout for viewing without changing the pack.") {
                                session.showJigsawAssembly()
                            }.environment(\.pixelOverlayControls, true)
                        }
                    }
                }.padding(8)
            }
        }.background(Appearance.paper)
            .onChange(of: scene.cameraPresentation) { _, camera in
                guard canInspectAssembly else { return }
                if abs(camera.pitch - 90) < 0.01 {
                    workspace.view = .top
                } else if abs(camera.pitch - 35.26438968) < 0.01, abs(camera.yaw - 135) < 0.01 {
                    workspace.view = .isometric
                } else {
                    workspace.view = .orbit
                }
            }
    }

    private var structureChoices: some View {
        let choices = workspace.importChoices
        let groups = Dictionary(grouping: choices, by: JigsawNames.label)
        return VStack(alignment: .leading, spacing: Appearance.grid) {
            HStack {
                Text("Choose a structure").font(Appearance.body)
                Spacer(minLength: 0)
                IconActionButton(CommandIcon.cancel.symbol, title: "Cancel", detail: "Keep the previous pack and its view.", enabled: !busy) {
                    workspace.cancelImportChoice()
                }
            }
            PagedRows(count: choices.count, pageSize: 8, subject: "structures") { index in
                let id = choices[index]
                let label = JigsawNames.label(id)
                let title = (groups[label]?.count ?? 0) > 1 ? "\(label) (\(id))" : label
                HStack(spacing: 8) {
                    IconActionButton(CommandIcon.forward.symbol, title: "View " + title, detail: id, enabled: !busy) {
                        session.applicationRoot.chooseJigsawStructure(id)
                    }
                    Text(title).font(Appearance.body).lineLimit(1)
                }
            }
        }
        .padding(Appearance.panelPadding).frame(maxWidth: 340).background(Appearance.paper).border(Appearance.muted)
    }

    private var requestStatus: some View {
        VStack(alignment: .leading, spacing: 8) {
            if busy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(workspace.message).font(Appearance.note)
                    if let start = workspace.startedAt {
                        TimelineView(.periodic(from: start, by: 1)) { context in
                            Text("\(Int(context.date.timeIntervalSince(start))) s").font(Appearance.note).monospacedDigit()
                        }
                    }
                    IconActionButton(CommandIcon.stop.symbol, title: "Stop", detail: "Cancel this request and keep the previous assembly.") {
                        workspace.cancel()
                        session.application.jigsawCommandTask?.cancel()
                    }
                }.padding(8).background(Appearance.paper)
            }
            if !workspace.error.isEmpty {
                PanelNote(workspace.error).foregroundStyle(.red).textSelection(.enabled).padding(8).background(Appearance.paper)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            PixelActionGroup {
                IconActionButton(
                    CommandIcon.newVariation.symbol, title: "New variation",
                    detail: "Roll a random seed and generate another layout of this pack.",
                    disabledReason: busy ? "Wait for the current request" : workspace.generationUnavailable
                ) {
                    session.generateJigsawAssembly()
                }.accessibilityIdentifier("jigsaw.roll")
                IconActionButton(
                    "gearshape", title: "Generator and details", detail: "Choose the local generator, repeat a seed or inspect pack issues.",
                    selected: settingsShown
                ) {
                    session.applicationRoot.jigsawSettingsShown.toggle()
                }
            }
            Text(workspace.project?.title ?? "Jigsaw").font(Appearance.body).lineLimit(1)
            IconActionButton(CommandIcon.cancel.symbol, title: "Close Jigsaw pack", detail: "Close this assembly and return to Jigsaw.", enabled: !busy) {
                session.closeJigsawProject()
            }
            Spacer(minLength: 0)
            PixelActionGroup {
                ForEach(JigsawView.allCases, id: \.self) { view in
                    IconActionButton(
                        symbol(view), title: view.rawValue, detail: "View this assembly in \(view.rawValue). The pack stays unchanged.",
                        enabled: canInspectAssembly, selected: workspace.view == view
                    ) {
                        scene.chooseJigsawView(view)
                    }.accessibilityIdentifier("jigsaw.view." + String(describing: view))
                }
                PixelIconToggle(
                    "point.3.connected.trianglepath.dotted", title: "Connections", detail: "Show confirmed joints in this layout.",
                    isOn: $workspace.connectionsShown)
                IconActionButton(
                    "scope", title: "Fit assembly", detail: "Frame the whole assembly without changing its layout.", enabled: canInspectAssembly
                ) {
                    scene.fitJigsawAssembly()
                }
            }
        }.padding(8).background(Appearance.paper).border(Appearance.muted)
    }

    private func symbol(_ view: JigsawView) -> String {
        switch view {
        case .orbit: "cube"
        case .top: "square"
        case .isometric: "cube.transparent"
        }
    }
}
