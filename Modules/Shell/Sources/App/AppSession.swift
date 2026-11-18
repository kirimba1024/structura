import Assets
import Foundation
import Jigsaw
import Observation
import Rendering
import WorldModel

struct ClipboardSnapshot: Sendable {
    let id = UUID()
    let value: BlockClipboard
    let anchor: BlockPosition
}

@Observable @MainActor final class AppSession {
    let options: LaunchOptions
    let preferences: WorkspacePreferences
    let issues: IssueLog
    let catalog: DocumentCatalog
    var resourcePacks: [URL]
    var chosenClient: URL?
    var clipboard: ClipboardSnapshot?
    @ObservationIgnored private(set) var clipboardRequest: UUID?
    private let installedClient = MinecraftClient.automatic()
    var documentSessions: [DocumentSession] { [document].compactMap { $0 } + workshop.documents }
    var client: URL? { options.assets ?? chosenClient ?? installedClient }
    @ObservationIgnored weak var document: DocumentSession?
    @ObservationIgnored let resources = ResourceMaterials()
    @ObservationIgnored let commandArtwork = CommandArtworkStore()
    @ObservationIgnored let renderMaterials = RenderMaterialStore()
    @ObservationIgnored lazy var exit = ApplicationExit(application: self)
    @ObservationIgnored lazy var workshop = StructureWorkshop(application: self)
    @ObservationIgnored lazy var individual = IndividualSession()
    let jigsaw: JigsawWorkspace
    var jigsawCommandBusy = false
    @ObservationIgnored var jigsawCommandTask: Task<Void, Never>?

    func beginClipboardCopy() -> UUID {
        let request = UUID()
        clipboardRequest = request
        return request
    }

    init(options: LaunchOptions, preferences: WorkspacePreferences, issues: IssueLog?) {
        self.options = options
        self.preferences = preferences
        let issues = issues ?? IssueLog(directory: nil, mode: options.diagnostics)
        self.issues = issues
        jigsaw = JigsawWorkspace { issues.report("Jigsaw: " + $0) }
        jigsaw.runtimeJava = preferences.jigsawRuntime["java"]
        jigsaw.runtimeServer = preferences.jigsawRuntime["server"]
        jigsaw.runtimeEula = preferences.jigsawRuntime["eula"]
        catalog = DocumentCatalog(preferences: preferences, issues: issues)
        resourcePacks = options.packs.isEmpty ? preferences.resourcePacks : options.packs
        if let client = preferences.client {
            if FileManager.default.fileExists(atPath: client.path) {
                chosenClient = client
            } else {
                issues.report("Saved Minecraft client is unavailable: \(client.path). Choose a client in Resources.")
            }
        }
    }
}
