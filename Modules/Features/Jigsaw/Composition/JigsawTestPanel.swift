import Jigsaw
import PixelUI
import SwiftUI

struct JigsawTestPanel: View {
    let session: DocumentSession
    @Bindable private var workspace: JigsawWorkspace

    init(session: DocumentSession) {
        self.session = session
        workspace = session.application.jigsaw
    }

    private var busy: Bool { workspace.busy || session.application.jigsawCommandBusy }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelNote("Experimental runtime runner. Game validation is still pending; protocol tests cover process start and Stop.")
            PanelNote("Vanilla Minecraft 1.21.1 · Java 21. Runs without a window, with a 1 GiB heap and a 180 s deadline. No downloads.")
            runtimeFile("Java 21", value: workspace.runtimeJava, kind: .java)
            runtimeFile("Server JAR", value: workspace.runtimeServer, kind: .server)
            runtimeFile("Accepted eula.txt", value: workspace.runtimeEula, kind: .eula)
            Link("Minecraft EULA", destination: URL(string: "https://www.minecraft.net/eula")!).font(Appearance.note)
            PixelPicker(
                title: "Test mode", selection: $workspace.runtimeMode, values: JigsawRuntimeConfiguration.Mode.allCases,
                label: { mode in
                    switch mode {
                    case .assembly: "Minecraft assembly"
                    case .natural: "Natural generation"
                    case .terrainCopy: "Placement on a world copy"
                    }
                })
            if workspace.runtimeMode == .terrainCopy {
                runtimeFile("Source world", value: workspace.runtimeWorld, kind: .world)
                PanelNote("Close the source in Minecraft. Only a verified temporary copy is opened by the server; copy budget 4 GiB.")
            }
            TextField("World seed", text: $workspace.runtimeSeed).modifier(PixelTextFieldAppearance()).help(
                "World seed for new test worlds. A terrain copy keeps its saved seed.")
            HStack(spacing: 4) {
                PixelIntegerField("X", value: $workspace.runtimeX, range: -29_990_000...29_990_000, detail: "Test origin X")
                PixelIntegerField(
                    "Y", value: $workspace.runtimeY, range: -64...319, detail: "Console origin Y. Structure height settings control the generated height.")
                PixelIntegerField("Z", value: $workspace.runtimeZ, range: -29_990_000...29_990_000, detail: "Test origin Z")
            }
            PanelNote(
                workspace.runtimeMode == .natural
                    ? "Locate a naturally generated start near this origin, load its area and verify its saved pieces. This does not measure spawn frequency."
                    : "Place the configured structure with Minecraft. This checks assembly and placement; it does not check natural spawn frequency.")
            HStack(spacing: 4) {
                IconActionButton("play", title: "Run Minecraft test", detail: "Snapshot the project and run one isolated local server.") {
                    session.testJigsaw()
                }
                .disabled(busy || workspace.hasPendingInput || workspace.runtimeJava == nil || workspace.runtimeServer == nil || workspace.runtimeEula == nil)
                IconActionButton("stop", title: "Stop Minecraft test", detail: "Stop and reap this test's Java process; keep its diagnostic files.") {
                    workspace.cancel()
                }.disabled(!workspace.busy || workspace.writing)
                if let result = workspace.lastTest {
                    IconActionButton("map", title: "Open test world", detail: "Open the saved result after its server has stopped.") {
                        session.applicationRoot.open(result.world)
                    }.disabled(busy)
                }
            }
            if let result = workspace.lastTest {
                Text("\(result.chunks) chunks · \(result.pieces.count) saved natural pieces\n\(result.point.x), \(result.point.y), \(result.point.z)").font(
                    Appearance.note)
                Text(result.directory.path).font(Appearance.note).textSelection(.enabled)
                PanelNote(
                    "Result belongs to project snapshot " + result.projectSHA256.prefix(12)
                        + ". Runtime logs and the project snapshot are stored beside this test world.")
            }
        }
    }

    private func runtimeFile(_ title: String, value: URL?, kind: JigsawRuntimeFile) -> some View {
        Button {
            session.chooseJigsawRuntimeFile(kind)
        } label: {
            Text(value?.lastPathComponent ?? title + "…").lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(PixelButtonStyle(expands: true)).help(title + (value.map { "\n" + $0.path } ?? "")).disabled(busy)
    }
}
