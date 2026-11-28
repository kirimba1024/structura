import Jigsaw
import PixelUI
import SwiftUI

struct JigsawRoomView: View {
    let session: DocumentSession
    @Bindable private var workspace: JigsawWorkspace
    @State private var settingsShown = false
    private var scene: DocumentSession { session.workshop.activeEditor ?? session }
    private var busy: Bool { workspace.busy || session.application.jigsawCommandBusy }

    init(session: DocumentSession) {
        self.session = session
        workspace = session.application.jigsaw
    }

    var body: some View {
        if workspace.showsStart {
            JigsawStartView(session: session)
        } else {
            ZStack(alignment: .topLeading) {
                if scene.isJigsawAssembly {
                    ViewportHost(session: scene)
                    JigsawAssemblyOverlay(session: scene)
                } else {
                    Appearance.paper
                }
                VStack(alignment: .leading, spacing: 8) {
                    header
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
                    Spacer(minLength: 0)
                    if scene.isJigsawAssembly {
                        Text((scene.jigsawScene?.seed).map { "Seed \($0)" } ?? "Prepared layout")
                            .font(Appearance.note).textSelection(.enabled).padding(8).background(Appearance.paper)
                    }
                }.padding(8)
                if !scene.isJigsawAssembly, !busy {
                    VStack(spacing: 12) {
                        if workspace.project?.assembly == nil {
                            Text("This pack needs a generated layout.").font(Appearance.body)
                            Text(workspace.generationUnavailable ?? "Choose New variation to generate a layout.")
                                .font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                        } else {
                            Text("The prepared assembly is ready to view.").font(Appearance.body)
                            IconActionButton("eye", title: "Show assembly", detail: "Prepare the saved layout for viewing without changing the pack.") {
                                session.showJigsawAssembly()
                            }
                        }
                    }.padding(20).background(Appearance.paper).frame(maxWidth: 420)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.background(Appearance.paper)
                .onChange(of: workspace.busy) { _, busy in
                    if busy { settingsShown = false }
                }
                .onChange(of: scene.cameraPresentation) { _, camera in
                    if abs(camera.pitch - 90) < 0.01 {
                        workspace.view = .top
                    } else if abs(camera.pitch - 35.26438968) < 0.01, abs(camera.yaw - 135) < 0.01 {
                        workspace.view = .isometric
                    } else {
                        workspace.view = .orbit
                    }
                }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            PixelActionGroup {
                IconActionButton(CommandIcon.back.symbol, title: session.returnDocumentTitle, detail: "Keep this view and return to the previous document.") {
                    session.workshop.returnToDocument()
                }
                IconActionButton(CommandIcon.open.symbol, title: "Open Jigsaw…", detail: "Open one prepared project or datapack ZIP.", enabled: !busy) {
                    session.applicationRoot.openJigsawProject()
                }
                TextActionButton(
                    "New variation", symbol: CommandIcon.newVariation.symbol,
                    detail: "Generate another layout of this pack with a new seed. The previous result stays visible until it is ready.",
                    disabledReason: busy ? "Wait for the current request" : workspace.generationUnavailable, prominent: true
                ) {
                    session.generateJigsawAssembly()
                }.accessibilityIdentifier("jigsaw.roll")
                IconActionButton(
                    "gearshape", title: "Generator and details", detail: "Choose the local generator, repeat a seed or inspect pack issues.",
                    selected: settingsShown
                ) {
                    settingsShown.toggle()
                }.hintPopover(isPresented: $settingsShown) { JigsawPanel(session: session).padding(8).frame(width: 340) }
            }
            Text(workspace.project?.title ?? "Jigsaw").font(Appearance.body).lineLimit(1)
            Spacer(minLength: 0)
            PixelActionGroup {
                ForEach(JigsawView.allCases, id: \.self) { view in
                    IconActionButton(
                        symbol(view), title: view.rawValue, detail: "View this assembly in \(view.rawValue). The pack stays unchanged.",
                        enabled: scene.isJigsawAssembly && !busy, selected: workspace.view == view
                    ) {
                        scene.chooseJigsawView(view)
                    }.accessibilityIdentifier("jigsaw.view." + String(describing: view))
                }
                PixelIconToggle(
                    "point.3.connected.trianglepath.dotted", title: "Connections", detail: "Show confirmed joints in this layout.",
                    isOn: $workspace.connectionsShown)
                IconActionButton(
                    "scope", title: "Fit assembly", detail: "Frame the whole assembly without changing its layout.", enabled: scene.isJigsawAssembly && !busy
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
