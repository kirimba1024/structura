import Jigsaw
import JigsawCore
import PixelUI
import SwiftUI

struct JigsawMinecraftExamplesView: View {
    let session: DocumentSession
    @Bindable private var workspace: JigsawWorkspace
    @State private var pageIndex = 0

    init(session: DocumentSession) {
        self.session = session
        workspace = session.application.jigsaw
    }

    private var busy: Bool { workspace.busy || session.application.jigsawCommandBusy || workspace.minecraftExamplesLoading }

    var body: some View {
        let page = ListPage(index: pageIndex, total: workspace.minecraftExamples.count, size: 6)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    IconActionButton(
                        CommandIcon.cancel.symbol, title: "Close Minecraft examples", detail: "Keep the current project and close the example list."
                    ) {
                        workspace.cancel()
                        workspace.stopBrowsingMinecraftExamples()
                    }
                    Text("Minecraft examples").font(Appearance.title)
                    Spacer(minLength: 0)
                }
                Text("Choose a local building set to inspect and generate variations.")
                    .font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                if busy {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(workspace.minecraftExamplesLoading ? "Reading local examples…" : workspace.message).font(Appearance.note)
                        IconActionButton(CommandIcon.stop.symbol, title: "Stop loading", detail: "Cancel loading and keep the current pack.") {
                            workspace.cancel()
                        }
                    }
                }
                if !workspace.minecraftExamplesError.isEmpty {
                    PanelNote(workspace.minecraftExamplesError).foregroundStyle(.red).textSelection(.enabled)
                    HStack(spacing: 4) {
                        IconActionButton(
                            CommandIcon.open.symbol, title: "Choose Minecraft client…",
                            detail: "Choose an installed Minecraft client containing jigsaw examples."
                        ) {
                            session.chooseClient()
                        }
                        IconActionButton(CommandIcon.refresh.symbol, title: "Try again", detail: "Read jigsaw examples from the selected local client again.") {
                            workspace.loadMinecraftExamples(session.client)
                        }
                    }.buttonStyle(PixelButtonStyle()).disabled(busy)
                } else if !workspace.minecraftExamplesLoading, workspace.minecraftExamples.isEmpty {
                    PanelNote("No jigsaw examples were found in this client.")
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 8)], spacing: 8) {
                    ForEach(page.rows, id: \.self) { index in
                        let example = workspace.minecraftExamples[index]
                        let reason = workspace.minecraftExampleFailures[example.id] ?? example.unavailableReason
                        Button {
                            session.importMinecraftJigsawExample(example)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    ActionIcon(example.id.contains("village") ? "house" : "building.2", size: 32).accessibilityHidden(true)
                                    Text(example.title).font(Appearance.body).lineLimit(2)
                                }
                                Text(reason ?? "A building set from your local Minecraft client.")
                                    .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(3)
                                    .frame(height: 44, alignment: .topLeading)
                            }.padding(12).frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
                                .contentShape(Rectangle())
                        }.buttonStyle(PixelButtonStyle(expands: true, horizontalPadding: 0, height: nil))
                            .disabled(busy || reason != nil)
                            .accessibilityLabel("View " + example.title)
                            .hoverHint(example.title + "\n" + (reason ?? "Open this building set for viewing without changing the client."))
                    }
                }
                ListPageControls(page, subject: "examples") { pageIndex = $0 }
                if !workspace.minecraftExampleFailures.isEmpty {
                    IconActionButton(
                        CommandIcon.refresh.symbol, title: "Check examples again", detail: "Retry reading the local examples that could not be loaded."
                    ) {
                        workspace.loadMinecraftExamples(session.client)
                    }.disabled(busy)
                }
                if !workspace.error.isEmpty { PanelNote(workspace.error).foregroundStyle(.red).textSelection(.enabled) }
            }.padding(16).frame(maxWidth: 760).frame(maxWidth: .infinity, alignment: .center)
        }.background(Appearance.paper).foregroundStyle(Appearance.ink)
            .accessibilityElement(children: .contain).accessibilityLabel("Minecraft example browser")
            .task(id: session.client) { workspace.loadMinecraftExamples(session.client) }
            .onChange(of: page.index) { _, value in pageIndex = value }
            .onDisappear { workspace.stopBrowsingMinecraftExamples() }
    }
}
