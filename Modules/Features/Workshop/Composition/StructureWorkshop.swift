import Workshop
import PixelUI
import Voxel
import Meshing
import Minecraft
import Formats
import Document
import WorldFiles
import Concurrency
import WorldModel
import SwiftUI
import UniformTypeIdentifiers
import Observation

@Observable @MainActor final class StructureWorkshop {
    var editor: DocumentSession? { application?.document?.workshopDocument }
    var documents: [DocumentSession] { [editor].compactMap { $0 } }
    var active = false { didSet { updateTerrainActivity() } }
    let collection: StructureCollection
    var collectionShown = false {
        didSet {
            if !collectionShown { collection.suspend() }
            updateTerrainActivity()
        }
    }
    private(set) var busy = false
    private(set) var opening: DocumentSession?
    private weak var application: AppSession?
    private var parent: DocumentSession? { application?.document }
    private let files = WorkPool(name: "Structure workspace",count: 1)
    private var choosing = false
    private var creation: Task<Void,Never>?

    init(application: AppSession) {
        self.application = application
        collection = StructureCollection(store: CollectionNotesStore(directory: application.preferences.collectionNotesDirectory),work: files,report: { [issues = application.issues] in issues.report($0) })
    }

    func browseCollection() {
        guard let parent,!parent.closing,parent.openingStage == nil,!busy,!choosing,!parent.exit.busy else { return }
        (activeEditor ?? parent).releaseInput()
        collectionShown = true
        if let folder = collection.listing?.root ?? application?.preferences.structureCollection { collection.load(folder) }
    }

    func openCollectionEntry(_ entry: CollectionEntry,revision: UUID) async throws {
        guard collectionShown,collection.accepts(entry,revision: revision) else { throw CancellationError() }
        try await openForEditing(entry.file)
    }

    func chooseCollectionFolder() {
        guard let parent,collectionShown,!busy,!choosing,!collection.saving else { return }
        parent.releaseInput()
        let panel = NSOpenPanel()
        panel.title = "Choose structure collection"
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = false
        panel.directoryURL = collection.listing?.root ?? application?.preferences.structureCollection
        let document = parent.editing,navigation = parent.workspaceRevision
        choosing = true
        Task {
            defer { choosing = false }
            guard let folder = await parent.chooseFile(panel),collectionShown,!parent.closing,
                  parent.editing === document,parent.workspaceRevision == navigation else { return }
            collection.load(folder)
        }
    }
    var activeEditor: DocumentSession? { active ? editor : nil }
    var documentForPresentation: DocumentSession? { activeEditor ?? parent }
    var documentCommandRestriction: String? { collectionShown ? "Close the structure collection to edit the active document." : nil }

    private func updateTerrainActivity() {
        guard let parent else { return }
        let current = activeEditor ?? parent
        for document in [parent]+documents { document.setTerrainActive(!collectionShown && document === current) }
    }

    func createEmpty() {
        guard let parent,!busy,!choosing else { return }
        choosing = true
        let document = parent.editing,navigation = parent.workspaceRevision
        let version = document?.structure?.clipboard.dataVersion,world = parent.players.world
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Structura").appendingPathComponent(UUID().uuidString)
        creation = Task {
            defer { choosing = false; creation = nil }
            do {
                let version = try await files.run {
                    let version = try version ?? world.map { try WorldMetadata.read($0.appendingPathComponent("level.dat"))["Data"]?["DataVersion"]?.integer ?? MinecraftTarget.dataVersion } ?? MinecraftTarget.dataVersion
                    return version
                }
                guard parent.editing === document,parent.workspaceRevision == navigation,!parent.closing else { return }
                let value = BlockClipboard(dataVersion: version,size: SIMD3(16,16,16),palette: [BlockState.air],indices: Array(repeating: 0,count: 4096),objects: [])
                try await create(value,to: directory.appendingPathComponent("Untitled structure.nbt"),newStructure: true)
            } catch { parent.issues.report("Unable to create the structure: "+error.localizedDescription) }
        }
    }

    func waitUntilReady() async { await creation?.value; await editor?.waitForOpening() }

    func openFile() {
        guard let parent,!busy,!choosing else { return }
        parent.releaseInput()
        let panel = NSOpenPanel()
        panel.title = "Open structure"
        panel.allowedContentTypes = StructureFormat.extensions.compactMap { UTType(filenameExtension: $0) }
        let document = parent.editing,navigation = parent.workspaceRevision
        choosing = true
        Task {
            defer { choosing = false }
            guard let file = await parent.chooseFile(panel),parent.editing === document,parent.workspaceRevision == navigation else { return }
            do { try await openForEditing(file) }
            catch { parent.issues.report("Unable to open the structure: "+error.localizedDescription) }
        }
    }

    func openForEditing(_ file: URL) async throws { try await replace(with: file) }

    func openForPlacement(_ file: URL) async throws {
        let previous = editor,target = parent?.editing
        try await replace(with: file)
        guard let child = editor,child !== previous else { return }
        await child.waitForOpening()
        guard editor === child else { throw CancellationError() }
        guard parent?.editing === target else { throw CancellationError() }
        guard parent?.editing != nil else { return }
        guard child.editing != nil else {
            returnToDocument()
            throw WorldError.invalid(child.details)
        }
        try await placeInDocument()
    }

    func editSelected() { parent?.isolateSelection() }

    func create(_ value: BlockClipboard,to file: URL,newStructure: Bool = false) async throws {
        if newStructure {
            let source = try await files.run { try StructureSource(value: value,file: file) }
            try await replace(with: file,newStructure: true,structure: source)
        } else {
            try await replace(with: file) { try StructureFormat.write(value,to: file) }
        }
    }

    private func replace(with file: URL,newStructure: Bool = false,structure: StructureSource? = nil,write: (@Sendable () throws -> Void)? = nil) async throws {
        guard !busy,let parent,!parent.closing,!parent.exit.busy else { return }
        busy = true
        defer { busy = false }
        let previous = editor,previousEditing = previous?.editing,document = parent.editing,navigation = parent.workspaceRevision
        let previousNavigation = previous?.workspaceRevision
        if let write { try await files.run(write) }
        guard !parent.closing,!parent.exit.busy,editor === previous,parent.editing === document,parent.workspaceRevision == navigation,!Task.isCancelled else { return }
        let child = DocumentSession(options: parent.options, application: parent.application)
        child.dialogs.window = parent.dialogs.window
        child.inheritedEnvironment = parent.sceneEnvironment
        child.inheritedDimension = parent.sceneDimension
        opening = child
        defer { opening = nil }
        child.open(file,preparedMaterials: parent.editing?.exportMaterials,newStructure: newStructure,preparedStructure: structure)
        do {
            await withTaskCancellationHandler {
                await child.waitForOpening()
            } onCancel: {
                Task { @MainActor in child.cancelOpening() }
            }
            guard opening === child,!parent.closing,!parent.exit.busy,editor === previous,parent.editing === document,parent.workspaceRevision == navigation,
                  previous?.editing === previousEditing,previous?.workspaceRevision == previousNavigation,!Task.isCancelled else { throw CancellationError() }
            guard child.editing != nil else {
                guard child.openingFailure != nil else { throw CancellationError() }
                throw WorldError.invalid(child.details)
            }
            if let previous,!(await previous.confirmClose()) { throw CancellationError() }
            guard opening === child,!parent.closing,!parent.exit.busy,editor === previous,parent.editing === document,parent.workspaceRevision == navigation,
                  previous?.editing === previousEditing,previous?.workspaceRevision == previousNavigation,!Task.isCancelled else { throw CancellationError() }
            parent.workshopDocument = child
            opening = nil
            parent.individual.cancel()
            parent.releaseInput()
            active = true
            collectionShown = false
            await previous?.shutdown()
        } catch {
            await child.shutdown()
            if error is CancellationError { return }
            throw error
        }
    }

    func resume() {
        guard let parent,let editor,editor.canNavigateWorkspace,!busy else { return }
        parent.showScene()
        active = true
        editor.showScene()
        editor.focusScene?()
    }

    func returnToDocument() {
        creation?.cancel()
        if let pending = opening {
            opening = nil
            pending.cancelOpening()
            editor?.dialogs.cancel()
        }
        parent?.individual.cancel()
        editor?.releaseInput()
        active = false
        parent?.editing?.isolation = nil
        parent?.showScene()
    }

    func placeInDocument() async throws {
        guard !busy,let parent,let child = editor,let source = child.editing,let target = parent.editing,
              parent.canChangeEditorMode,child.canChangeEditorMode else { return }
        guard source.preview == nil,!source.brushModel.strokeActive,!source.objectModel.drafts.isDirty else { throw WorldError.invalid("Apply the structure's pending changes before placing it") }
        guard target.preview == nil,!target.brushModel.strokeActive,!parent.entityTransform.hasPlayerPreview else { throw WorldError.invalid("Apply or cancel the destination preview before placing the structure") }
        let navigation = parent.workspaceRevision,sourceNavigation = child.workspaceRevision,wasActive = active
        busy = true
        defer { busy = false }
        guard let bounds = await source.document.bounds else { return }
        let captured = try await source.document.readSelection(SelectionRequest(selection: bounds))
        let revision = await source.document.revision
        try Task.checkCancellation()
        guard parent.editing === target,editor === child,child.editing === source,parent.canNavigateWorkspace,child.canNavigateWorkspace,parent.sheet == nil,child.sheet == nil,
              parent.workspaceRevision == navigation,child.workspaceRevision == sourceNavigation,active == wasActive else { throw CancellationError() }
        guard revision == captured.revision,!source.busy,!source.fileBusy,!source.objectModel.drafts.isDirty,source.preview == nil,!source.brushModel.strokeActive else { throw WorldError.invalid("The structure changed while preparing placement. Try again with the current result.") }
        guard !target.busy,!target.fileBusy,target.preview == nil,!target.brushModel.strokeActive,!parent.entityTransform.hasPlayerPreview else { throw WorldError.invalid("Apply or cancel the destination preview before placing the structure") }
        returnToDocument()
        let anchor = captured.value.isEntityOnly ? BlockPosition.zero : BlockPosition(x: captured.value.size.x/2,y: 0,z: captured.value.size.z/2)
        try parent.placeCopy(captured.value,blocks: true,creatures: true,anchor: anchor)
    }

    func useInDocument() async throws {
        guard !busy,let parent,let source = editor?.editing,let target = parent.editing,source.structure != nil else { return }
        busy = true
        defer { busy = false }
        await source.settleCurrentAction()
        guard source.preview == nil else { throw WorldError.invalid("Apply or cancel the preview before using the structure") }
        guard let bounds = await source.document.bounds else { return }
        let captured = try await source.document.readSelection(SelectionRequest(selection: bounds))
        guard parent.editing === target else { throw CancellationError() }
        target.showVirtual(captured.value,name: source.structure?.file.deletingPathExtension().lastPathComponent ?? "Structure")
        returnToDocument()
    }

    func close() async {
        guard !busy,let parent,!parent.closing,!parent.exit.busy,let editor else { return }
        busy = true
        defer { busy = false }
        guard await editor.confirmClose(),self.editor === editor,!parent.closing,!parent.exit.busy else { return }
        returnToDocument()
        await editor.shutdown()
        parent.workshopDocument = nil
    }
}

struct WorkshopContainer: View {
    @Bindable var session: DocumentSession
    @Bindable var workshop: StructureWorkshop

    init(session: DocumentSession) { self.session = session; workshop = session.workshop }

    var body: some View {
        let document = workshop.documentForPresentation ?? session
        Group {
            if workshop.collectionShown { StructureCollectionPanel(session: session) }
            else {
                WorkspaceView(session: workshop.activeEditor ?? session)
            }
        }
            .sheet(item: Binding(get: { document.sheet },set: { value in
                if document.sheet == .exit && value == nil { document.exit.continueEditing() }
                else { document.sheet = value }
            })) { sheet in WorkspaceSheetContent(session: document,sheet: sheet) }
            .onChange(of: workshop.collectionShown) { _,_ in updateTitle() }
            .onChange(of: workshop.active) { _,_ in updateTitle() }
            .onChange(of: (workshop.activeEditor ?? session).title,initial: true) { _,_ in updateTitle() }
    }

    private func updateTitle() {
        session.dialogs.window?.title = workshop.collectionShown ? "Structure collection" : (workshop.activeEditor ?? session).title
    }
}
