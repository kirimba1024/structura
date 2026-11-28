import Jigsaw
import JigsawCore
import PixelUI
import SwiftUI

struct JigsawStartView: View {
    let session: DocumentSession
    private var workspace: JigsawWorkspace { session.application.jigsaw }
    private var busy: Bool { workspace.busy || session.application.jigsawCommandBusy }

    var body: some View {
        if workspace.browsingMinecraftExamples {
            JigsawMinecraftExamplesView(session: session)
        } else {
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(workspace.importChoices.isEmpty ? "Jigsaw" : "Choose a structure").font(Appearance.title)
                        Text("Explore a whole assembly, inspect its connections and roll the dice for another layout.")
                            .font(Appearance.body).foregroundStyle(Appearance.secondaryInk)
                        if workspace.importChoices.isEmpty {
                            PixelActionGroup {
                                IconActionButton(
                                    CommandIcon.open.symbol, title: "Open Jigsaw…", detail: "Open a .structurajigsaw project or datapack ZIP.", enabled: !busy
                                ) {
                                    session.applicationRoot.openJigsawProject()
                                }.accessibilityIdentifier("jigsaw.open")
                                IconActionButton(
                                    "cube.transparent", title: "Explore a ready example", detail: "View five connected rooms without configuring a generator.",
                                    enabled: !busy
                                ) {
                                    session.applicationRoot.openJigsawExample()
                                }.accessibilityIdentifier("jigsaw.example")
                                IconActionButton(
                                    "building.2", title: "Minecraft examples", detail: "Browse building sets from your selected local Minecraft client.",
                                    enabled: !busy
                                ) {
                                    session.showMinecraftJigsawExamples()
                                }
                            }
                            Text("You can also drop a prepared project or datapack ZIP here.")
                                .font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                        } else {
                            ForEach(workspace.importChoices, id: \.self) { id in
                                HStack(spacing: 8) {
                                    IconActionButton(CommandIcon.forward.symbol, title: "View " + JigsawNames.label(id), detail: id, enabled: !busy) {
                                        session.applicationRoot.chooseJigsawStructure(id)
                                    }
                                    Text(JigsawNames.label(id)).font(Appearance.body)
                                }
                            }
                            IconActionButton("xmark", title: "Cancel", detail: "Keep the previous pack and its view.", enabled: !busy) {
                                workspace.cancelImportChoice()
                            }
                        }
                        if busy {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(workspace.message).font(Appearance.note)
                                IconActionButton(CommandIcon.stop.symbol, title: "Stop", detail: "Cancel this request and keep the previous pack.") {
                                    workspace.cancel()
                                    session.application.jigsawCommandTask?.cancel()
                                }
                            }
                        }
                        if !workspace.error.isEmpty { PanelNote(workspace.error).foregroundStyle(.red).textSelection(.enabled) }
                    }.padding(24).frame(maxWidth: 600)
                        .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
                }.background(Appearance.paper).foregroundStyle(Appearance.ink)
            }.accessibilityElement(children: .contain).accessibilityLabel("Jigsaw start")
                .overlay(alignment: .topLeading) {
                    IconActionButton("arrow.left", title: session.returnDocumentTitle, detail: "Return to the previous document without changing the pack.") {
                        session.workshop.returnToDocument()
                    }.padding(8)
                }
        }
    }
}
