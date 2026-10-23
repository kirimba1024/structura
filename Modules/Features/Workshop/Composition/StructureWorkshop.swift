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
    var active = false
    private(set) var busy = false
    private(set) var opening: DocumentSession?
    private weak var application: AppSession?
    private var parent: DocumentSession? { application?.document }
    private let files = WorkPool(name: "Structure workspace",count: 1)
    private var choosing = false
    private var creation: Task<Void,Never>?

    init(application: AppSession) { self.application = application }
    var activeEditor: DocumentSession? { active ? editor : nil }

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

    func editSelected(isolated: Bool = false) {
        guard let parent,let editing = parent.editing,!busy,!choosing,!editing.busy,!editing.fileBusy,
              editing.preview == nil else { return }
        let request = isolated ? editing.selectionRequest : editing.regionRequest,virtual = editing.virtualStructure?.value
        guard request != nil || virtual != nil else { return }
        let selection = editing.selectionModel.targetVersion,previous = editor
        let point = request?.selection.lower
        let position = point.map { "Source origin \($0.x), \($0.y), \($0.z)" } ?? ""
        let provenance = StructureProvenance(document: parent.documentName ?? "Untitled",target: editing.selectionIdentity?.title ?? editing.selectionName,position: position,isolated: isolated)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Structura").appendingPathComponent(UUID().uuidString)
        parent.releaseInput()
        let navigation = parent.workspaceRevision
        choosing = true
        creation = Task {
            defer { choosing = false; creation = nil }
            do {
                let value: BlockClipboard
                if let virtual { value = virtual }
                else if let request { value = try await editing.document.readSelection(request).value }
                else { return }
                guard parent.editing === editing,parent.workspaceRevision == navigation,editing.selectionModel.targetVersion == selection,!parent.closing,!Task.isCancelled else { return }
                try await create(value,to: directory.appendingPathComponent("Untitled structure.nbt"),newStructure: true,provenance: provenance)
                if isolated,let child = activeEditor,child !== previous,let copy = child.editing {
                    child.choosePointerTool(.select)
                    copy.selectDocument()
                    if request?.entity != nil,let bounds = copy.documentBounds,
                       let column = try await copy.document.column(bounds.lower.column),let entity = column.entities.first {
                        guard activeEditor === child,!Task.isCancelled else { return }
                        copy.select(entity)
                    }
                    guard activeEditor === child,!Task.isCancelled else { return }
                    child.showScene()
                    child.startSelecting()
                    child.frameSelection()
                }
            } catch {
                if !(error is CancellationError) { parent.issues.report("Unable to create the structure workspace: "+error.localizedDescription) }
            }
        }
    }

    func create(_ value: BlockClipboard,to file: URL,newStructure: Bool = false,provenance: StructureProvenance? = nil) async throws {
        if newStructure {
            let source = try await files.run { try StructureSource(value: value,file: file) }
            try await replace(with: file,newStructure: true,structure: source,provenance: provenance)
        } else {
            try await replace(with: file,provenance: provenance) { try StructureFormat.write(value,to: file) }
        }
    }

    private func replace(with file: URL,newStructure: Bool = false,structure: StructureSource? = nil,provenance: StructureProvenance? = nil,write: (@Sendable () throws -> Void)? = nil) async throws {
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
            child.structureProvenance = provenance
            parent.workshopDocument = child
            opening = nil
            parent.individual.cancel()
            parent.releaseInput()
            active = true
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
        WorkspaceView(session: workshop.activeEditor ?? session)
            .onChange(of: workshop.active) { _,_ in updateTitle() }
            .onChange(of: (workshop.activeEditor ?? session).title,initial: true) { _,_ in updateTitle() }
    }

    private func updateTitle() {
        session.dialogs.window?.title = (workshop.activeEditor ?? session).title
    }
}

struct WorkshopDraftMenu: View {
    let session: DocumentSession
    @Bindable var workshop: StructureWorkshop
    init(session: DocumentSession) { self.session = session.applicationRoot; workshop = session.workshop }
    var body: some View {
        Menu {
            if let editor = workshop.editor {
                    Text(editor.documentContextTitle).font(Appearance.note).lineLimit(1)
                    if workshop.active {
                        Button(session.returnDocumentTitle) { editor.showWorld() }
                        Button(session.editing?.structure == nil ? "Place in world" : "Place in document") {
                            Task {
                                do { try await workshop.placeInDocument() }
                                catch { session.issues.report(error.localizedDescription) }
                            }
                        }.disabled(session.editing == nil || editor.editing == nil || session.editing?.preview != nil || editor.editing?.busy == true || session.editing?.busy == true)
                            .hoverHint("Choose a position in the destination, inspect the copy, then Apply")
                    } else { Button("Edit copy") { workshop.resume() } }
                    Button("Close draft") { Task { await workshop.close() } }
            }
        } label: { Image(systemName: "cube.box").foregroundStyle(workshop.active ? Appearance.accent : Appearance.ink) }
            .menuStyle(.borderlessButton).frame(width: 28).disabled(workshop.editor == nil || workshop.busy).hoverHint("Structure draft · Show world, edit copy or place it").accessibilityLabel("Structure draft")
    }
}
