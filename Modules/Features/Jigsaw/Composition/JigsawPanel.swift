import AppKit
import Jigsaw
import PixelUI
import SwiftUI

struct JigsawPanel: View {
    let session: DocumentSession
    @Bindable private var workspace: JigsawWorkspace
    private var busy: Bool { workspace.busy || session.application.jigsawCommandBusy }

    init(session: DocumentSession) {
        self.session = session
        workspace = session.application.jigsaw
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Generator").font(Appearance.body)
                PanelNote("Experimental · Minecraft 1.21.1 / Java 21. One local process, up to 1 GiB heap and 180 s.")
                runtimeFile("Java 21", value: workspace.runtimeJava, kind: .java)
                runtimeFile("Server JAR", value: workspace.runtimeServer, kind: .server)
                runtimeFile("Accepted eula.txt", value: workspace.runtimeEula, kind: .eula)
                HStack(spacing: 8) {
                    Text("Seed").font(Appearance.note)
                    TextField("", text: $workspace.runtimeSeed).modifier(PixelTextFieldAppearance()).accessibilityLabel("Next variation seed")
                    IconActionButton(
                        "arrow.clockwise", title: "Repeat seed", detail: "Generate this pack using the entered 64-bit seed.",
                        enabled: !busy && Int64(workspace.runtimeSeed) != nil, disabledReason: repeatSeedUnavailable
                    ) {
                        guard let seed = Int64(workspace.runtimeSeed) else { return }
                        session.generateJigsawAssembly(seed: seed)
                    }
                }.disabled(busy)
                HStack(spacing: 8) {
                    Text("Result details").font(Appearance.note)
                    IconActionButton(
                        "doc.on.doc", title: "Copy result details", detail: "Copy the accepted seed, source fingerprint and available runtime details."
                    ) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(resultDetails, forType: .string)
                    }
                }
                Text(resultDetails).font(Appearance.note).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if !workspace.findings.isEmpty {
                    Text("Issues").font(Appearance.body)
                    ForEach(Array(workspace.findings.enumerated()), id: \.offset) { _, finding in
                        HStack(alignment: .top, spacing: 8) {
                            if let part = finding.part, let instance = workspace.project?.assembly?.instances.first(where: { $0.part == part }) {
                                IconActionButton("scope", title: "Focus affected part", detail: "Inspect the source of this issue without changing the pack.") {
                                    session.workshop.activeEditor?.fitJigsawAssembly(part: instance.id)
                                }
                            }
                            Text(finding.message).font(Appearance.note).foregroundStyle(finding.severity == "error" ? Color.red : Appearance.secondaryInk)
                        }
                    }
                }
            }
        }.frame(maxHeight: 480)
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
            IconActionButton("folder", title: "Choose " + title, detail: value?.path ?? "Choose an existing local file. Nothing is downloaded.", enabled: !busy)
            {
                session.chooseJigsawRuntimeFile(kind)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Appearance.note)
                Text(value?.lastPathComponent ?? "Not configured").font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
            }
        }
    }
}
