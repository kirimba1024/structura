import AppKit
import Jigsaw
import PixelUI
import SwiftUI

struct JigsawPanel: View {
    let session: DocumentSession
    @Bindable private var workspace: JigsawWorkspace
    private var busy: Bool { workspace.busy || session.application.jigsawCommandBusy }
    @State private var setupExpanded = false
    @State private var detailsExpanded = false
    var maximumHeight: CGFloat = 440

    init(session: DocumentSession, maximumHeight: CGFloat = 440) {
        self.session = session
        workspace = session.application.jigsaw
        self.maximumHeight = maximumHeight
        _setupExpanded = State(initialValue: workspace.runtimeJava == nil || workspace.runtimeServer == nil || workspace.runtimeEula == nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                PixelActionGroup {
                    TextActionButton(
                        "New variation", symbol: "dice", detail: "Generate another layout and keep the accepted assembly until it is ready.",
                        disabledReason: busy ? "Wait for the current request" : workspace.generationUnavailable, prominent: true
                    ) { session.generateJigsawAssembly() }
                    IconActionButton(
                        "arrow.clockwise", title: "Repeat seed", detail: "Generate this pack using the entered 64-bit seed.",
                        disabledReason: busy ? "Wait for the current request" : repeatSeedUnavailable
                    ) {
                        guard let seed = Int64(workspace.runtimeSeed) else { return }
                        session.generateJigsawAssembly(seed: seed)
                    }
                    IconActionButton(
                        CommandIcon.stop.symbol, title: "Stop generation", detail: "Cancel this request and keep the previous assembly.",
                        disabledReason: busy ? nil : "No generation is running"
                    ) {
                        workspace.cancel()
                        session.application.jigsawCommandTask?.cancel()
                    }
                    IconActionButton("doc.on.doc", title: "Copy result details", detail: "Copy the accepted seed, fingerprint and runtime details.") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(resultDetails, forType: .string)
                    }
                }
                HStack(spacing: 8) {
                    Text("Seed").font(Appearance.note)
                    TextField("", text: $workspace.runtimeSeed).modifier(PixelTextFieldAppearance()).accessibilityLabel("Next variation seed")
                        .hoverHint(
                            "Next variation seed\n"
                                + PixelIntegerField.explanation(
                                    range: Int.min...Int.max,
                                    detail: "Repeat seed starts a request; the accepted result details keep their own seed."))
                }.disabled(busy)
            }.padding(Appearance.panelPadding)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            ContentSizedScrollView(maximumHeight: max(28, maximumHeight - Appearance.controlHeight * 2 - Appearance.panelPadding * 2 - 9)) {
                VStack(alignment: .leading, spacing: 8) {
                    DisclosureGroup("Generator setup", isExpanded: $setupExpanded) {
                        VStack(alignment: .leading, spacing: 8) {
                            PanelNote("Experimental · Minecraft 1.21.1 / Java 21. One local process, up to 1 GiB heap and 180 s.")
                            runtimeFile("Java 21", value: workspace.runtimeJava, kind: .java)
                            runtimeFile("Server JAR", value: workspace.runtimeServer, kind: .server)
                            runtimeFile("Accepted eula.txt", value: workspace.runtimeEula, kind: .eula)
                        }.padding(.top, 4)
                    }
                    DisclosureGroup("Result details", isExpanded: $detailsExpanded) {
                        Text(resultDetails).font(Appearance.note).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    if !workspace.findings.isEmpty {
                        Text("Issues").font(Appearance.body)
                        ForEach(Array(workspace.findings.enumerated()), id: \.offset) { _, finding in
                            HStack(alignment: .top, spacing: 8) {
                                if let part = finding.part, let instance = workspace.project?.assembly?.instances.first(where: { $0.part == part }) {
                                    IconActionButton(
                                        "scope", title: "Focus affected part", detail: "Inspect the source of this issue without changing the pack."
                                    ) {
                                        session.workshop.activeEditor?.fitJigsawAssembly(part: instance.id)
                                    }
                                }
                                Text(finding.message).font(Appearance.note).foregroundStyle(finding.severity == "error" ? Color.red : Appearance.secondaryInk)
                            }
                        }
                    }
                }.padding(Appearance.panelPadding)
            }
        }
    }

    private var resultDetails: String {
        let scene = session.workshop.activeEditor
        return scene?.isJigsawAssembly == true ? scene?.jigsawScene?.details ?? workspace.variationDetails : workspace.variationDetails
    }

    private var repeatSeedUnavailable: String? {
        if Int64(workspace.runtimeSeed) == nil { return "Enter a whole number from −9223372036854775808 to 9223372036854775807" }
        return workspace.generationUnavailable
    }

    private func runtimeFile(_ title: String, value: URL?, kind: JigsawRuntimeFile) -> some View {
        HStack(spacing: 8) {
            IconActionButton(
                CommandIcon.open.symbol, title: "Choose " + title, detail: value?.path ?? "Choose an existing local file. Nothing is downloaded.",
                enabled: !busy
            ) {
                session.chooseJigsawRuntimeFile(kind)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Appearance.note)
                Text(value?.lastPathComponent ?? "Not configured").font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
            }
        }
    }
}
