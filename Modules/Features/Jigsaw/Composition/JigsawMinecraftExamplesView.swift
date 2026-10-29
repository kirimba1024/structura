import Jigsaw
import JigsawCore
import PixelUI
import SwiftUI

struct JigsawMinecraftExamplesView: View {
    let session: DocumentSession
    @Bindable private var workspace: JigsawWorkspace

    init(session: DocumentSession) { self.session = session; workspace = session.application.jigsaw }

    private var busy: Bool { workspace.busy || session.application.jigsawCommandBusy || workspace.minecraftExamplesLoading }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    IconActionButton("arrow.uturn.backward", title: "Back to project", detail: "Keep the current project and leave the example list.") {
                        workspace.cancel()
                        workspace.stopBrowsingMinecraftExamples()
                    }
                    Text("Minecraft examples").font(Appearance.title)
                    Spacer(minLength: 0)
                }
                Text("Choose a building set, make your own copy, then explore and change it in 3D.")
                    .font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Name your copy").font(Appearance.body)
                    TextField("", text: $workspace.newProjectName, prompt: Text("My village").foregroundStyle(Appearance.secondaryInk))
                        .modifier(PixelTextFieldAppearance()).accessibilityLabel("Minecraft copy name")
                }.frame(maxWidth: 400).disabled(busy)
                if busy {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(workspace.minecraftExamplesLoading ? "Reading local examples…" : workspace.message).font(Appearance.note)
                        IconActionButton("stop", title: "Stop loading", detail: "Cancel the copy and keep the current project.") { workspace.cancel() }
                    }
                }
                if !workspace.minecraftExamplesError.isEmpty {
                    PanelNote(workspace.minecraftExamplesError).foregroundStyle(.red).textSelection(.enabled)
                    HStack(spacing: 4) {
                        Button("Choose Minecraft client…") { session.chooseClient() }
                        Button("Try again") { workspace.loadMinecraftExamples(session.client) }
                    }.buttonStyle(PixelButtonStyle()).disabled(busy)
                } else if !workspace.minecraftExamplesLoading, workspace.minecraftExamples.isEmpty {
                    PanelNote("No jigsaw examples were found in this client.")
                }
                if workspace.hasPendingInput { PanelNote("Go back and apply or discard the current fields before making a copy.") }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 8)], spacing: 8) {
                    ForEach(workspace.minecraftExamples) { example in
                        let reason = workspace.minecraftExampleFailures[example.id] ?? example.unavailableReason
                        Button { session.importMinecraftJigsawExample(example) } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    PixelActionGlyph(example.id.contains("village") ? "house" : "building.2")
                                        .fill(reason == nil ? Appearance.accent : Appearance.secondaryInk, style: FillStyle(antialiased: false)).frame(width: 32, height: 32).accessibilityHidden(true)
                                    Text(example.title).font(Appearance.body).lineLimit(2)
                                }
                                Text(reason ?? "A ready-made set of buildings to explore. Click to make your own copy.")
                                    .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(3)
                                    .frame(height: 44, alignment: .topLeading)
                                HStack(spacing: 4) {
                                    Text(reason == nil ? "Check and copy" : "Not available yet").font(Appearance.note)
                                    if reason == nil {
                                        ActionIcon("arrow.right").frame(width: 16, height: 16)
                                    }
                                }.foregroundStyle(reason == nil ? Appearance.accent : Appearance.secondaryInk)
                            }.padding(12).frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
                                .contentShape(Rectangle())
                        }.buttonStyle(JigsawStartCardStyle())
                            .disabled(busy || workspace.hasPendingInput || reason != nil)
                            .accessibilityLabel("Create " + example.title + " copy")
                            .hoverHint(example.title + "\n" + (reason ?? "Check the source, create a separate project and open its starting building."))
                    }
                }
                if !workspace.minecraftExampleFailures.isEmpty {
                    Button("Check examples again") { workspace.loadMinecraftExamples(session.client) }.buttonStyle(PixelButtonStyle()).disabled(busy)
                }
                if !workspace.error.isEmpty { PanelNote(workspace.error).foregroundStyle(.red).textSelection(.enabled) }
            }.padding(16).frame(maxWidth: 760).frame(maxWidth: .infinity, alignment: .center)
        }.background(Appearance.paper).foregroundStyle(Appearance.ink)
            .accessibilityElement(children: .contain).accessibilityLabel("Minecraft example browser")
            .task(id: session.client) { workspace.loadMinecraftExamples(session.client) }
            .onDisappear { workspace.stopBrowsingMinecraftExamples() }
    }
}
