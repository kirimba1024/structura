import Concurrency
import DataEditing
import Document
import Formats
import Meshing
import Minecraft
import Observation
import PixelUI
import SwiftUI
import UniformTypeIdentifiers
import Voxel
import Workshop
import WorldFiles
import WorldModel

@Observable @MainActor final class StructureWorkshop {
    var editor: DocumentSession? {
        jigsawActive ? parent?.jigsawDocument : isolatedActive ? parent?.isolatedDocument : parent?.workshopDocument ?? parent?.isolatedDocument
    }
    var documents: [DocumentSession] { [parent?.workshopDocument, parent?.isolatedDocument, parent?.jigsawDocument].compactMap { $0 } }
    var isJigsawRoom: Bool { active && jigsawActive }
    var active = false { didSet { updateTerrainActivity() } }
    let collection: StructureCollection
    var collectionShown = false {
        didSet {
            if !collectionShown { collection.suspend() }
            updateTerrainActivity()
        }
    }
    private var isolatedActive = false
    private var jigsawActive = false
    private weak var isolationSource: DocumentSession?
    private var isolationReturnsToJigsaw = false
    private weak var jigsawSource: DocumentSession?
    private(set) var busy = false
    private(set) var opening: DocumentSession?
    private weak var application: AppSession?
    private var parent: DocumentSession? { application?.document }
    private let files = WorkPool(name: "Structure workspace", count: 1)
    private var choosing = false
    private var creation: Task<Void, Never>?
    private(set) var capturingIsolation = false

    init(application: AppSession) {
        self.application = application
        collection = StructureCollection(
            store: CollectionNotesStore(directory: application.preferences.collectionNotesDirectory), work: files,
            report: { [issues = application.issues] in issues.report($0) })
    }

    func browseCollection() {
        guard let parent, !parent.closing, parent.openingStage == nil, !busy, !choosing, !parent.exit.busy else { return }
        (activeEditor ?? parent).releaseInput()
        collectionShown = true
        if let folder = collection.listing?.root ?? application?.preferences.structureCollection { collection.load(folder) }
    }

    func openCollectionEntry(_ entry: CollectionEntry, revision: UUID) async throws {
        guard collectionShown, collection.accepts(entry, revision: revision) else { throw CancellationError() }
        try await openForEditing(entry.file)
    }

    func chooseCollectionFolder() {
        guard let parent, collectionShown, !busy, !choosing, !collection.saving else { return }
        parent.releaseInput()
        let panel = NSOpenPanel()
        panel.title = "Choose structure collection"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.directoryURL = collection.listing?.root ?? application?.preferences.structureCollection
        let document = parent.editing
        let navigation = parent.workspaceRevision
        choosing = true
        Task {
            defer { choosing = false }
            guard let folder = await parent.chooseFile(panel), collectionShown, !parent.closing,
                parent.editing === document, parent.workspaceRevision == navigation
            else { return }
            collection.load(folder)
        }
    }
    var activeEditor: DocumentSession? { active ? editor : nil }
    var documentForPresentation: DocumentSession? { activeEditor ?? parent }
    var documentCommandRestriction: String? { collectionShown ? "Close the structure collection to edit the active document." : nil }
    var isolationReturnDocument: DocumentSession? {
        guard let source = isolationSource, !source.closing, source === parent || documents.contains(where: { $0 === source }) else { return parent }
        return source
    }
    var jigsawReturnDocument: DocumentSession? {
        guard let source = jigsawSource, !source.closing, source === parent || documents.contains(where: { $0 === source }) else { return parent }
        return source
    }

    func showJigsaw(from source: DocumentSession) {
        guard !busy, !source.closing, source.canChangeEditorMode else { return }
        if !isJigsawRoom {
            if !source.isIsolatedWorkspace || !isolationReturnsToJigsaw { jigsawSource = source }
            source.showScene(preservingPreview: true)
        }
        (activeEditor ?? parent)?.releaseInput(preservingPreview: true)
        isolatedActive = false
        jigsawActive = true
        active = true
        collectionShown = false
        application?.jigsaw.shown = true
        editor?.revealSidePanels()
        editor?.showScene(preservingPreview: true)
        editor?.startSelecting()
        updateTerrainActivity()
    }

    private func updateTerrainActivity() {
        guard let parent else { return }
        let current = isJigsawRoom ? activeEditor : activeEditor ?? parent
        for document in [parent] + documents { document.setTerrainActive(!collectionShown && document === current) }
    }

    func createEmpty() {
        guard let source = activeEditor ?? parent else { return }
        createEmptyIsolation(from: source)
    }

    func waitUntilReady() async {
        await creation?.value
        await editor?.waitForOpening()
    }

    func openFile() {
        guard let source = activeEditor ?? parent, !busy, !choosing else { return }
        source.releaseInput(preservingPreview: true)
        let panel = NSOpenPanel()
        panel.title = "Open structure"
        panel.allowedContentTypes = StructureFormat.extensions.compactMap { UTType(filenameExtension: $0) }
        let document = source.editing
        let navigation = source.workspaceRevision
        choosing = true
        Task {
            defer { choosing = false }
            guard let file = await source.chooseFile(panel), source.editing === document, source.workspaceRevision == navigation else { return }
            do { try await openForEditing(file) } catch { source.issues.report("Unable to open the structure: " + error.localizedDescription) }
        }
    }

    func openForEditing(_ file: URL) async throws {
        let source = activeEditor ?? parent
        let origin = source?.isIsolatedWorkspace == true ? isolationReturnDocument : source
        let returningToJigsaw = source?.isIsolatedWorkspace == true ? isolationReturnsToJigsaw : isJigsawRoom
        try await replace(with: file, isolated: true, origin: origin, returnToJigsaw: returningToJigsaw)
    }
    func openJigsawPart(_ file: URL) async throws { try await replace(with: file, jigsaw: true) }

    func openForPlacement(_ file: URL) async throws {
        let previous = editor
        let target = parent?.editing
        try await replace(with: file)
        guard let child = editor, child !== previous else { return }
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

    func createEmptyIsolation(from source: DocumentSession) {
        guard !busy, !choosing, source.isolateWorkspaceUnavailable == nil, let editing = source.editing else { return }
        let navigation = source.workspaceRevision
        let returningToJigsaw = source.isIsolatedWorkspace ? isolationReturnsToJigsaw : isJigsawRoom
        let clipboard = editing.clipboard
        let value = IsolateSpace.empty(
            dataVersion: editing.structure?.clipboard.dataVersion ?? editing.worldDataVersion ?? MinecraftTarget.dataVersion)
        let location = FileManager.default.temporaryDirectory.appendingPathComponent("Structura").appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("Isolate.nbt")
        choosing = true
        capturingIsolation = true
        source.releaseInput(preservingPreview: true)
        creation = Task {
            defer {
                choosing = false
                capturingIsolation = false
                creation = nil
            }
            do {
                guard !source.closing, source.editing === editing, source.workspaceRevision == navigation else { return }
                try await create(
                    value, to: location, newStructure: true, isolated: true, origin: source.isIsolatedWorkspace ? isolationReturnDocument : source,
                    returnToJigsaw: returningToJigsaw)
                guard let child = activeEditor, child.isIsolatedWorkspace, let copy = child.editing else { return }
                copy.isolationTracksSelection = false
                copy.isolation = copy.documentBounds
                copy.clear()
                copy.retainClipboard(clipboard)
                child.startSelecting()
                await copy.isolationWork.wait()
            } catch is CancellationError {} catch { if !source.closing { source.issues.report("Unable to open Isolate: " + error.localizedDescription) } }
        }
    }

    func captureIsolation(from source: DocumentSession) {
        guard !busy, !choosing, let editing = source.editing else { return }
        let request = editing.selectionRequest
        let virtual = editing.virtualStructure
        guard request != nil || virtual != nil else { return }
        let navigation = source.workspaceRevision
        let revision = editing.documentRevision
        let context = source.activeDataContext?.id
        let returningToJigsaw = isJigsawRoom
        choosing = true
        capturingIsolation = true
        source.releaseInput(preservingPreview: true)
        let preview = editing.previewGeneration
        let initialDraft = editing.isolationCopyDraft
        creation = Task {
            defer {
                choosing = false
                capturingIsolation = false
                creation = nil
            }
            do {
                guard editing.matchesIsolationCopyDraft(initialDraft) else {
                    throw WorldError.invalid("The source data changed. Copy to Isolate again to include the latest input.")
                }
                let value: BlockClipboard
                let draft: NBTDraftSession.Draft?
                if let virtual {
                    value = virtual.value
                    draft = nil
                } else if let request {
                    let copy = try await editing.readIsolationCopy(request)
                    value = copy.value
                    draft = copy.draft
                } else {
                    return
                }
                try Task.checkCancellation()
                let current: @MainActor @Sendable () -> Bool = {
                    !source.closing && source.editing === editing && source.workspaceRevision == navigation && editing.documentRevision == revision
                        && source.activeDataContext?.id == context && editing.selectionRequest == request && editing.virtualStructure?.id == virtual?.id
                        && editing.previewGeneration == preview && editing.isolationCopyUnavailable == nil && editing.matchesIsolationCopyDraft(draft)
                }
                guard current() else { throw WorldError.invalid("The source data changed. Copy to Isolate again to include the latest input.") }
                let location = FileManager.default.temporaryDirectory.appendingPathComponent("Structura").appendingPathComponent(UUID().uuidString)
                    .appendingPathComponent("Isolated selection.nbt")
                let previous = parent?.isolatedDocument
                try await create(
                    value, to: location, newStructure: true, isolated: true, origin: source, returnToJigsaw: returningToJigsaw, stillCurrent: current)
                try Task.checkCancellation()
                guard let child = activeEditor, child !== previous, child.isIsolatedWorkspace, let copy = child.editing else {
                    guard current() else { throw WorldError.invalid("The source data changed. Copy to Isolate again to include the latest input.") }
                    return
                }
                copy.isolationTracksSelection = false
                if value.isEntityOnly, let entity = try WorldEntity.read(.list(type: 10, value.entities ?? [])).first {
                    copy.select(entity)
                }
                copy.isolation = copy.documentBounds
                child.startSelecting()
                child.modelPlayback.select(.still)
                child.frameSelection()
                await copy.isolationWork.wait()
                await child.waitForFraming()
                await parent?.terrainDemand.wait()
                await source.maps.waitUntilIdle()
            } catch is CancellationError {} catch {
                if !source.closing, !Task.isCancelled { source.issues.report("Unable to isolate selection: " + error.localizedDescription) }
            }
        }
    }

    func cancelIsolationCapture() {
        guard capturingIsolation else { return }
        creation?.cancel()
        opening?.cancelOpening()
    }

    func create(
        _ value: BlockClipboard, to file: URL, newStructure: Bool = false, isolated: Bool = false, origin: DocumentSession? = nil, returnToJigsaw: Bool = false,
        stillCurrent: (@MainActor () -> Bool)? = nil
    ) async throws {
        if newStructure {
            let source = try await files.run { try StructureSource(value: isolated ? IsolateSpace.preparing(value) : value, file: file) }
            try await replace(
                with: file, newStructure: true, structure: source, isolated: isolated, origin: origin, returnToJigsaw: returnToJigsaw,
                stillCurrent: stillCurrent)
        } else {
            try await replace(
                with: file, isolated: isolated, origin: origin, returnToJigsaw: returnToJigsaw, stillCurrent: stillCurrent,
                write: { try StructureFormat.write(value, to: file) })
        }
    }

    private func replace(
        with file: URL, newStructure: Bool = false, structure: StructureSource? = nil, isolated: Bool = false, origin: DocumentSession? = nil,
        jigsaw: Bool = false, returnToJigsaw: Bool = false, stillCurrent: (@MainActor () -> Bool)? = nil, write: (@Sendable () throws -> Void)? = nil
    ) async throws {
        guard !busy, let parent, !parent.closing, !parent.exit.busy else { return }
        busy = true
        defer { busy = false }
        let previous = jigsaw ? parent.jigsawDocument : isolated ? parent.isolatedDocument : parent.workshopDocument
        let previousEditing = previous?.editing
        let document = parent.editing
        let navigation = parent.workspaceRevision
        let previousNavigation = previous?.workspaceRevision
        let originEditing = origin?.editing
        let originNavigation = origin?.workspaceRevision
        let originRevision = originEditing?.documentRevision
        let selection = originEditing?.selectionRequest
        let virtual = originEditing?.virtualStructure?.id
        func isCurrent() -> Bool {
            let current = jigsaw ? parent.jigsawDocument : isolated ? parent.isolatedDocument : parent.workshopDocument
            return stillCurrent?() != false && !parent.closing && !parent.exit.busy && current === previous && parent.editing === document
                && parent.workspaceRevision == navigation && previous?.editing === previousEditing && previous?.workspaceRevision == previousNavigation
                && !Task.isCancelled && origin?.closing != true && origin?.editing === originEditing && origin?.workspaceRevision == originNavigation
                && originEditing?.documentRevision == originRevision && originEditing?.selectionRequest == selection
                && originEditing?.virtualStructure?.id == virtual
        }
        if let write { try await files.run(write) }
        guard isCurrent() else { return }
        let child = DocumentSession(options: parent.options, application: parent.application)
        child.isIsolatedWorkspace = isolated
        if jigsaw { child.jigsawProjectID = application?.jigsaw.identifier }
        child.dialogs.window = parent.dialogs.window
        if !isolated && !jigsaw {
            child.inheritedEnvironment = parent.sceneEnvironment
            child.inheritedDimension = parent.sceneDimension
        }
        opening = child
        defer { opening = nil }
        child.open(file, preparedMaterials: parent.editing?.exportMaterials, newStructure: newStructure, preparedStructure: structure)
        do {
            await withTaskCancellationHandler {
                await child.waitForOpening()
            } onCancel: {
                Task { @MainActor in child.cancelOpening() }
            }
            guard opening === child, isCurrent() else { throw CancellationError() }
            guard child.editing != nil else {
                guard child.openingFailure != nil else { throw CancellationError() }
                throw WorldError.invalid(child.details)
            }
            if let previous, !(await previous.confirmClose()) { throw CancellationError() }
            guard opening === child, isCurrent() else { throw CancellationError() }
            if jigsaw {
                if !isJigsawRoom { jigsawSource = activeEditor ?? parent }
                parent.jigsawDocument = child
                application?.jigsaw.shown = true
            } else if isolated {
                parent.isolatedDocument = child
                isolationSource = origin ?? parent
                isolationReturnsToJigsaw = returnToJigsaw
                application?.jigsaw.shown = false
            } else {
                parent.workshopDocument = child
            }
            isolatedActive = isolated
            jigsawActive = jigsaw
            opening = nil
            parent.individual.cancel()
            parent.releaseInput(preservingPreview: isolated)
            active = true
            collectionShown = false
            await previous?.shutdown()
        } catch {
            await child.shutdown()
            if error is CancellationError { return }
            throw error
        }
    }

    func resumeIsolation(from source: DocumentSession) {
        guard let room = parent?.isolatedDocument, room !== source, room.canNavigateWorkspace, !busy else { return }
        if !isJigsawRoom || jigsawReturnDocument !== room {
            isolationSource = source
            isolationReturnsToJigsaw = isJigsawRoom
        }
        resume(room)
    }

    func resume(_ document: DocumentSession? = nil) {
        guard let parent, let editor = document ?? editor, editor === parent || documents.contains(where: { $0 === editor }), editor.canNavigateWorkspace, !busy
        else { return }
        jigsawActive = editor === parent.jigsawDocument
        application?.jigsaw.shown = jigsawActive
        isolatedActive = editor === parent.isolatedDocument
        active = editor !== parent
        editor.showScene(preservingPreview: true)
        editor.focusScene?()
    }

    @discardableResult func returnToDocument() -> DocumentSession? {
        creation?.cancel()
        if let pending = opening {
            opening = nil
            pending.cancelOpening()
            editor?.dialogs.cancel()
        }
        parent?.individual.cancel()
        editor?.releaseInput(preservingPreview: true)
        let returningToJigsaw = isolatedActive && isolationReturnsToJigsaw
        let destination = jigsawActive ? jigsawReturnDocument : isolatedActive ? isolationReturnDocument : parent
        isolatedActive = destination === parent?.isolatedDocument
        jigsawActive = returningToJigsaw || destination === parent?.jigsawDocument
        active = returningToJigsaw || destination != nil && destination !== parent
        application?.jigsaw.shown = jigsawActive
        destination?.showScene(preservingPreview: true)
        return destination
    }

    func placeInDocument() async throws {
        guard !busy, let child = editor, let parent = child.isIsolatedWorkspace ? isolationReturnDocument : parent, let source = child.editing,
            let target = parent.editing,
            parent.canChangeEditorMode, child.canChangeEditorMode
        else { return }
        guard source.preview == nil, !source.brushModel.strokeActive, !source.objectModel.drafts.isDirty else {
            throw WorldError.invalid("Apply the structure's pending changes before placing it")
        }
        guard target.preview == nil, !target.brushModel.strokeActive, !parent.entityTransform.hasPlayerPreview else {
            throw WorldError.invalid("Apply or cancel the destination preview before placing the structure")
        }
        let navigation = parent.workspaceRevision
        let sourceNavigation = child.workspaceRevision
        let wasActive = active
        busy = true
        defer { busy = false }
        guard let bounds = await source.document.bounds else { return }
        let captured = try await source.document.readSelection(SelectionRequest(selection: bounds))
        let revision = await source.document.revision
        try Task.checkCancellation()
        guard parent.editing === target, editor === child, child.editing === source, parent.canNavigateWorkspace, child.canNavigateWorkspace,
            parent.sheet == nil, child.sheet == nil,
            parent.workspaceRevision == navigation, child.workspaceRevision == sourceNavigation, active == wasActive
        else { throw CancellationError() }
        guard revision == captured.revision, !source.busy, !source.fileBusy, !source.objectModel.drafts.isDirty, source.preview == nil,
            !source.brushModel.strokeActive
        else { throw WorldError.invalid("The structure changed while preparing placement. Try again with the current result.") }
        guard !target.busy, !target.fileBusy, target.preview == nil, !target.brushModel.strokeActive, !parent.entityTransform.hasPlayerPreview else {
            throw WorldError.invalid("Apply or cancel the destination preview before placing the structure")
        }
        returnToDocument()
        let anchor = captured.value.isEntityOnly ? BlockPosition.zero : BlockPosition(x: captured.value.size.x / 2, y: 0, z: captured.value.size.z / 2)
        try parent.placeCopy(captured.value, blocks: true, creatures: true, anchor: anchor)
    }

    func useInDocument() async throws {
        guard !busy, let child = editor, let parent = child.isIsolatedWorkspace ? isolationReturnDocument : parent, let source = child.editing,
            let target = parent.editing, source.structure != nil
        else { return }
        busy = true
        defer { busy = false }
        await source.settleCurrentAction()
        guard source.preview == nil else { throw WorldError.invalid("Apply or cancel the preview before using the structure") }
        guard let bounds = await source.document.bounds else { return }
        let captured = try await source.document.readSelection(SelectionRequest(selection: bounds))
        guard parent.editing === target else { throw CancellationError() }
        target.showVirtual(captured.value, name: source.structure?.file.deletingPathExtension().lastPathComponent ?? "Structure")
        returnToDocument()
    }

    func close(_ document: DocumentSession? = nil) async {
        guard !busy, let parent, !parent.closing, !parent.exit.busy, let editor = document ?? editor, documents.contains(where: { $0 === editor }) else {
            return
        }
        busy = true
        defer { busy = false }
        guard await editor.confirmClose(), documents.contains(where: { $0 === editor }), !parent.closing, !parent.exit.busy else { return }
        if activeEditor === editor { returnToDocument() }
        if parent.isolatedDocument === editor { parent.isolatedDocument = nil }
        if parent.workshopDocument === editor { parent.workshopDocument = nil }
        if parent.jigsawDocument === editor { parent.jigsawDocument = nil }
        await editor.shutdown()
    }
}

struct WorkshopContainer: View {
    @Bindable var session: DocumentSession
    @Bindable var workshop: StructureWorkshop

    init(session: DocumentSession) {
        self.session = session
        workshop = session.workshop
    }

    var body: some View {
        let document = workshop.documentForPresentation ?? session
        Group {
            if workshop.collectionShown {
                StructureCollectionPanel(session: session)
            } else {
                WorkspaceView(session: workshop.activeEditor ?? session)
                    .id(ObjectIdentifier(workshop.activeEditor ?? session))
            }
        }
        .sheet(
            item: Binding(
                get: { document.sheet },
                set: { value in
                    if document.sheet == .exit && value == nil { document.exit.continueEditing() } else { document.sheet = value }
                })
        ) { sheet in WorkspaceSheetContent(session: document, sheet: sheet) }
        .modifier(MinecraftActionArtwork(application: session.application, materials: document.editing?.exportMaterials))
        .onChange(of: workshop.collectionShown) { _, _ in updateTitle() }
        .onChange(of: workshop.active) { _, _ in updateTitle() }
        .onChange(of: (workshop.activeEditor ?? session).title, initial: true) { _, _ in updateTitle() }
    }

    private func updateTitle() {
        session.dialogs.window?.title = workshop.collectionShown ? "Structure collection" : (workshop.activeEditor ?? session).title
    }
}
