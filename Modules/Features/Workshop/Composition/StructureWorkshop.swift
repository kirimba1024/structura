import Concurrency
import DataEditing
import Document
import Editing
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
    struct CollectionOpenFailure {
        let file: URL
        let name: String
        let message: String
        fileprivate let context: UUID
    }

    var editor: DocumentSession? {
        if jigsawActive {
            guard let scene = parent?.jigsawAssemblyDocument, scene.jigsawScene?.projectID == application?.jigsaw.identifier else { return nil }
            return scene
        }
        return parent?.isolatedDocument
    }
    var documents: [DocumentSession] { [parent?.isolatedDocument, parent?.jigsawAssemblyDocument, parent?.jigsawEmptyDocument].compactMap { $0 } }
    var isJigsawRoom: Bool { active && jigsawActive }
    var active = false { didSet { updateTerrainActivity() } }
    var preparingEditor: Bool { opening != nil || collectionOpenEntry != nil || creation != nil || choosing || capturingIsolation }
    let collection: StructureCollection
    var collectionShown = false {
        didSet {
            if !collectionShown {
                cancelCollectionOpen()
                collection.suspend()
            }
            updateTerrainActivity()
        }
    }
    private var isolatedActive = false
    private var jigsawActive = false
    private weak var isolationSource: DocumentSession?
    private var isolationReturnsToJigsaw = false
    private weak var jigsawSource: DocumentSession?
    private(set) var busy = false
    private(set) var librarySave: Task<Void, Never>?
    private(set) var librarySaveMessage = ""
    private(set) var opening: DocumentSession?
    private(set) var collectionOpenEntry: CollectionEntry?
    private var collectionOpenTask: Task<Void, Never>?
    private var openFailure: CollectionOpenFailure?
    private weak var application: AppSession?
    private var parent: DocumentSession? { application?.document }
    private let files: WorkPool
    private var choosing = false
    private var creation: Task<Void, Never>?
    var placingLibraryCopy: Bool { (activeEditor ?? parent)?.editing?.fileSelection.running == true }
    private(set) var capturingIsolation = false

    init(application: AppSession, files: WorkPool = WorkPool(name: "Structure workspace", count: 1), notesStore: CollectionNotesStore? = nil) {
        self.application = application
        self.files = files
        collection = StructureCollection(
            store: notesStore ?? CollectionNotesStore(directory: application.preferences.collectionNotesDirectory), work: files,
            report: { [issues = application.issues] in issues.report($0) })
        collection.configureSavedCopies(directory: FragmentLibrary.directory, legacy: FragmentLibrary.legacyDirectory)
    }

    var hasAcceptedWrites: Bool { librarySave != nil || collection.saving }

    func waitForAcceptedWrites() async {
        await librarySave?.value
        await collection.waitForAcceptedWrites()
    }

    func browseCollection() {
        guard let parent, !parent.closing, parent.openingStage == nil, !busy, !choosing, !parent.exit.busy else { return }
        (activeEditor ?? parent).releaseInput()
        collectionShown = true
        if collection.saving {
            collection.refresh()
        } else if let folder = collection.requestedFolder ?? application?.preferences.structureCollection ?? collection.savedDirectory {
            collection.load(folder)
        }
    }

    var collectionOpenFailure: CollectionOpenFailure? {
        guard openFailure?.context == collection.contextRevision else { return nil }
        return openFailure
    }

    var collectionEntryToRetry: CollectionEntry? {
        guard collection.isReady, let failure = collectionOpenFailure else { return nil }
        return collection.listing?.entries.first { $0.file == failure.file }
    }

    func retryCollectionOpen() {
        guard let entry = collectionEntryToRetry else { return }
        openCollectionEntry(entry, revision: collection.revision)
    }

    func openCollectionEntry(_ entry: CollectionEntry, revision: UUID) {
        guard collectionShown, !busy, !choosing, !collection.saving, !placingLibraryCopy, collection.accepts(entry, revision: revision),
            let parent, !parent.closing, !parent.exit.busy
        else { return }
        let source = activeEditor ?? parent
        guard source.displayedOpeningStage == nil, source.editing?.fileBusy != true else { return }
        let editing = source.editing
        let navigation = source.workspaceRevision
        let previous = parent.isolatedDocument
        let origin = source.isIsolatedWorkspace ? isolationReturnDocument : source
        let returningToJigsaw = source.isIsolatedWorkspace ? isolationReturnsToJigsaw : isJigsawRoom
        let context = collection.contextRevision
        func isCurrent() -> Bool {
            !Task.isCancelled && collectionShown && collection.contextRevision == context && !parent.closing && !parent.exit.busy
                && documentForPresentation === source && !source.closing && source.editing === editing && source.workspaceRevision == navigation
                && parent.isolatedDocument === previous
        }

        busy = true
        openFailure = nil
        collectionOpenEntry = entry
        collectionOpenTask = Task {
            defer {
                collectionOpenEntry = nil
                collectionOpenTask = nil
                busy = false
            }
            do {
                guard isCurrent() else { return }
                if let saved = entry.savedCopy {
                    let structure = try await files.runCancellable { check in
                        try check()
                        let record = try FragmentLibrary.load(saved, check: check)
                        try check()
                        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Structura").appendingPathComponent(UUID().uuidString)
                            .appendingPathComponent(record.name.replacingOccurrences(of: "/", with: "-") + ".nbt")
                        return try StructureSource(value: IsolateSpace.preparing(record.clipboard), file: file)
                    }
                    guard isCurrent() else { throw CancellationError() }
                    try await replace(with: structure.file, structure: structure, origin: origin, returnToJigsaw: returningToJigsaw, stillCurrent: isCurrent)
                } else {
                    try await replace(with: entry.file, origin: origin, returnToJigsaw: returningToJigsaw, stillCurrent: isCurrent)
                }
            } catch is CancellationError {
            } catch {
                guard isCurrent() else { return }
                openFailure = CollectionOpenFailure(file: entry.file, name: entry.name, message: error.localizedDescription, context: context)
                application?.issues.report("Unable to open " + entry.name + ": " + error.localizedDescription)
            }
        }
    }

    @discardableResult func cancelCollectionOpen() -> Bool {
        guard collectionOpenEntry != nil else { return false }
        collectionOpenTask?.cancel()
        opening?.cancelOpening()
        return true
    }

    func pasteCollectionEntry(_ entry: CollectionEntry, revision: UUID) {
        guard collectionShown, !busy, !placingLibraryCopy, collection.accepts(entry, revision: revision),
            let target = activeEditor ?? parent
        else { return }
        target.pasteStructure(from: entry.file, saved: entry.savedCopy) { [weak self, weak target] in
            guard let self, let target else { return false }
            return self.collectionShown && self.collection.accepts(entry, revision: revision) && (self.activeEditor ?? self.parent) === target
        }
    }

    func pasteStructureFile() {
        guard collectionShown, !busy, !placingLibraryCopy, let target = activeEditor ?? parent else { return }
        let context = collection.contextRevision
        target.pasteStructure { [weak self, weak target] in
            guard let self, let target else { return false }
            return self.collectionShown && self.collection.contextRevision == context && (self.activeEditor ?? self.parent) === target
        }
    }

    func makeLibraryCopyInput() -> LibraryCopyInput? {
        if let copy = application?.clipboard {
            return LibraryCopyInput(clipboard: copy.value, name: copy.name, tags: copy.tags.joined(separator: ", "), anchor: copy.anchor)
        }
        guard let editing = documentForPresentation?.editing, let clipboard = editing.clipboard else { return nil }
        return LibraryCopyInput(clipboard: clipboard, name: "Copy", tags: "", anchor: editing.clipboardAnchor)
    }

    func saveClipboardToLibrary(_ input: LibraryCopyInput) {
        guard librarySave == nil, let directory = collection.savedDirectory else { return }
        librarySaveMessage = "Saving copy…"
        let record = input.record
        librarySave = Task {
            defer { librarySave = nil }
            do {
                _ = try await files.run { try FragmentLibrary.save(record, to: directory) }
                librarySaveMessage = "Copy saved to Structures"
                if collectionShown { collection.refresh() }
            } catch {
                librarySaveMessage = error.localizedDescription
                application?.issues.report("Save copy: " + error.localizedDescription)
            }
        }
    }

    func chooseCollectionFolder() {
        guard let parent, collectionShown, !busy, !choosing, !collection.saving else { return }
        parent.releaseInput()
        let panel = NSOpenPanel()
        panel.title = "Choose structures folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.directoryURL = collection.requestedFolder ?? application?.preferences.structureCollection
        let document = parent.editing
        let navigation = parent.workspaceRevision
        choosing = true
        Task {
            defer { choosing = false }
            guard let folder = await parent.chooseFile(panel), collectionShown, !parent.closing,
                parent.editing === document, parent.workspaceRevision == navigation
            else { return }
            application?.preferences.structureCollection = folder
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
        guard !busy, !source.closing, isJigsawRoom || source.editing == nil || source.canChangeEditorMode else { return }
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
        if isJigsawRoom, activeEditor == nil, !collectionShown {
            parent.openEmptyJigsawScene()
        } else if let empty = parent.jigsawEmptyDocument {
            parent.jigsawEmptyDocument = nil
            Task { await empty.shutdown() }
        }
        let current = isJigsawRoom ? activeEditor ?? parent.jigsawEmptyDocument : activeEditor ?? parent
        for document in [parent] + documents { document.setTerrainActive(!collectionShown && document === current) }
    }

    func createEmpty() {
        guard let source = activeEditor ?? parent else { return }
        createEmptyIsolation(from: source)
    }

    func waitUntilReady() async {
        await collectionOpenTask?.value
        await creation?.value
        await editor?.waitForOpening()
        if let editing = (activeEditor ?? parent)?.editing {
            await editing.fileSelection.wait()
            await editing.waitForDataChange()
        }
    }

    func openFile() {
        guard let source = documentForPresentation, !busy, !choosing, source.displayedOpeningStage == nil else { return }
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
            await openFile(file, from: source)
        }
    }

    func openStructureFile(_ file: URL) {
        guard let source = documentForPresentation else { return }
        Task { await openFile(file, from: source) }
    }

    private func openFile(_ file: URL, from source: DocumentSession) async {
        guard documentForPresentation === source, source.displayedOpeningStage == nil else { return }
        let document = source.editing
        let navigation = source.workspaceRevision
        let previous = parent?.isolatedDocument
        let opening = source.openingOverWorkspace ?? source
        let failureID = opening.openingFailure?.id
        do {
            try await openForEditing(file)
            if let installed = parent?.isolatedDocument, installed !== previous, let failureID, opening.openingFailure?.id == failureID {
                opening.dismissOpeningFailure()
            }
        } catch var failure as DocumentOpenFailure {
            guard documentForPresentation === source, source.editing === document, source.workspaceRevision == navigation else { return }
            failure.recovery = .structure
            failure.retry = { [weak self, weak source] in
                guard let self, let source else { return }
                Task { await self.openFile(file, from: source) }
            }
            source.presentOpeningFailure(failure)
        } catch is CancellationError {
            return
        } catch {
            source.issues.report("Unable to open the structure: " + error.localizedDescription)
        }
    }

    func openForEditing(_ file: URL, using setup: WorkPool? = nil) async throws {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let source = activeEditor ?? parent
        let origin = source?.isIsolatedWorkspace == true ? isolationReturnDocument : source
        let returningToJigsaw = source?.isIsolatedWorkspace == true ? isolationReturnsToJigsaw : isJigsawRoom
        let previous = parent?.isolatedDocument
        try await replace(with: file, origin: origin, returnToJigsaw: returningToJigsaw, setup: setup)
        if let current = parent?.isolatedDocument, current !== previous, let storage = current.editing?.structure?.file {
            current.preferences.rememberOpened(storage, kind: .structure)
        }
    }

    func createEmptyIsolation(from source: DocumentSession) {
        guard !busy, !choosing, !source.closing, !source.exit.busy, source.displayedOpeningStage == nil, !source.application.resourcesChanging,
            !source.application.jigsawCommandBusy, !source.application.jigsaw.busy
        else { return }
        if !isJigsawRoom {
            if !collectionShown, source.editing != nil, source.isolateWorkspaceUnavailable != nil { return }
            if let editing = source.editing, editing.busy || editing.fileBusy || editing.preview != nil || editing.brushModel.strokeActive { return }
        }
        let editing = source.editing
        let navigation = source.workspaceRevision
        let returningToJigsaw = source.isIsolatedWorkspace ? isolationReturnsToJigsaw : isJigsawRoom
        let clipboard = editing?.clipboard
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
                try await openEmptyIsolation(from: source, returningToJigsaw: returningToJigsaw)
                guard let child = activeEditor, child.isIsolatedWorkspace, let copy = child.editing else { return }
                copy.isolationTracksSelection = false
                copy.isolation = copy.documentBounds
                copy.clear()
                if application?.clipboard == nil { copy.retainClipboard(clipboard) }
                await copy.isolationWork.wait()
            } catch is CancellationError {} catch { if !source.closing { source.issues.report("Unable to create structure: " + error.localizedDescription) } }
        }
    }

    func canPlaceInNewIsolate(from source: DocumentSession) -> Bool {
        source === parent && source.isolatedDocument == nil && !active && !busy && !preparingEditor && !collectionShown
            && source.isolateWorkspaceUnavailable == nil && source.editing?.structure == nil && source.editing?.preview == nil
            && source.editing?.brushModel.strokeActive == false
    }

    func placeInNewIsolate(
        _ value: BlockClipboard, from source: DocumentSession, task: Task<Void, Never>, accepting: @escaping @MainActor () throws -> Void
    ) async throws {
        guard canPlaceInNewIsolate(from: source) else { throw CancellationError() }
        choosing = true
        capturingIsolation = true
        creation = task
        defer {
            choosing = false
            capturingIsolation = false
            creation = nil
        }
        try await openEmptyIsolation(
            from: source, returningToJigsaw: false,
            stillCurrent: { [self] in parent === source && source.isolatedDocument == nil && !active && !collectionShown },
            preparingPlacement: { child in
                try Task.checkCancellation()
                guard source.isolatedDocument == nil, let copy = child.editing else { throw CancellationError() }
                copy.isolationTracksSelection = false
                copy.isolation = copy.documentBounds
                child.paletteTab = .init(clipboard: value)
                try copy.placeIndividual(value, stamping: true)
                child.startSelecting()
                try accepting()
            })
    }

    private func openEmptyIsolation(
        from source: DocumentSession, returningToJigsaw: Bool, stillCurrent: (@MainActor () async -> Bool)? = nil,
        preparingPlacement: (@MainActor (DocumentSession) throws -> Void)? = nil
    ) async throws {
        let editing = source.editing
        let value = IsolateSpace.empty(
            dataVersion: editing?.structure?.clipboard.dataVersion ?? editing?.worldDataVersion ?? MinecraftTarget.dataVersion)
        let location = FileManager.default.temporaryDirectory.appendingPathComponent("Structura").appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("New structure.nbt")
        let origin = source.isIsolatedWorkspace ? isolationReturnDocument : source
        try await create(
            value, to: location, origin: origin, returnToJigsaw: returningToJigsaw, stillCurrent: stillCurrent, preparingPlacement: preparingPlacement)
    }

    func captureIsolation(from source: DocumentSession, ready: (@MainActor (DocumentSession) -> Void)? = nil) {
        guard !busy, !choosing, source.commandContext != .jigsaw, let editing = source.editing else { return }
        let request = editing.selectionRequest
        let virtual = editing.virtualStructure
        guard request != nil || virtual != nil else { return }
        let returningToJigsaw = isJigsawRoom
        choosing = true
        capturingIsolation = true
        source.releaseInput(preservingPreview: true)
        let initialDraft = editing.isolationCopyDraft
        creation = Task {
            defer {
                choosing = false
                capturingIsolation = false
                creation = nil
            }
            let sourceChanged = WorldError.invalid("The source data changed. Open the selection in Isolate again.")
            do {
                guard editing.matchesIsolationCopyDraft(initialDraft) else { throw sourceChanged }
                let value: BlockClipboard
                let draft: NBTEditInput.Snapshot?
                let dependencies: DocumentDependencies?
                if let virtual {
                    value = virtual.value
                    draft = nil
                    dependencies = nil
                } else if let request {
                    let copy = try await editing.readIsolationCopy(request)
                    value = copy.value
                    draft = copy.draft
                    dependencies = copy.dependencies
                } else {
                    return
                }
                try Task.checkCancellation()
                let current: @MainActor @Sendable () async -> Bool = {
                    guard !source.closing, source.editing === editing, editing.selectionRequest == request,
                        editing.virtualStructure?.id == virtual?.id, editing.isolationCopyUnavailable == nil, editing.matchesIsolationCopyDraft(draft)
                    else { return false }
                    if let dependencies, let request {
                        return await editing.document.matches(dependencies, in: request.dependencyBounds)
                    }
                    return true
                }
                guard await current() else { throw sourceChanged }
                let location = FileManager.default.temporaryDirectory.appendingPathComponent("Structura").appendingPathComponent(UUID().uuidString)
                    .appendingPathComponent("Isolated selection.nbt")
                let previous = parent?.isolatedDocument
                try await create(value, to: location, origin: source, returnToJigsaw: returningToJigsaw, stillCurrent: current)
                try Task.checkCancellation()
                guard let child = activeEditor, child !== previous, child.isIsolatedWorkspace, let copy = child.editing else {
                    guard await current() else { throw sourceChanged }
                    return
                }
                copy.isolationTracksSelection = false
                if value.isEntityOnly, let entity = try WorldEntity.read(.list(type: 10, value.entities ?? []), dataVersion: value.dataVersion).first {
                    copy.select(entity)
                } else {
                    copy.select(value.selection(at: .zero))
                }
                copy.isolation = copy.documentBounds
                child.startSelecting()
                ready?(child)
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
        _ value: BlockClipboard, to file: URL, origin: DocumentSession? = nil, returnToJigsaw: Bool = false, stillCurrent: (@MainActor () async -> Bool)? = nil,
        preparingPlacement: (@MainActor (DocumentSession) throws -> Void)? = nil
    ) async throws {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let source = try await files.run { try StructureSource(value: IsolateSpace.preparing(value), file: file) }
        try await replace(
            with: file, structure: source, origin: origin, returnToJigsaw: returnToJigsaw, stillCurrent: stillCurrent, preparingPlacement: preparingPlacement)
    }

    private func replace(
        with file: URL, structure: StructureSource? = nil, origin: DocumentSession? = nil, returnToJigsaw: Bool = false,
        setup: WorkPool? = nil,
        stillCurrent: (@MainActor () async -> Bool)? = nil, preparingPlacement: (@MainActor (DocumentSession) throws -> Void)? = nil
    ) async throws {
        guard let parent, !parent.closing, !parent.exit.busy else { return }
        let previous = parent.isolatedDocument
        let previousEditing = previous?.editing
        let document = parent.editing
        let navigation = parent.workspaceRevision
        let previousNavigation = previous?.workspaceRevision
        let originEditing = origin?.editing
        let originNavigation = origin?.workspaceRevision
        let originRevision = originEditing?.documentRevision
        let selection = originEditing?.selectionRequest
        let virtual = originEditing?.virtualStructure?.id
        func isCurrent() async -> Bool {
            guard !parent.closing, !parent.exit.busy, parent.editing === document, parent.isolatedDocument === previous,
                previous?.editing === previousEditing, !Task.isCancelled, origin?.closing != true, origin?.editing === originEditing
            else { return false }
            if let stillCurrent { return await stillCurrent() }
            return parent.workspaceRevision == navigation && previous?.workspaceRevision == previousNavigation
                && origin?.workspaceRevision == originNavigation && originEditing?.documentRevision == originRevision
                && originEditing?.selectionRequest == selection && originEditing?.virtualStructure?.id == virtual
        }
        guard await isCurrent() else { return }
        var reopensPreviousFile = false
        if structure == nil, let previous, let previousFile = previousEditing?.structure?.storageFile {
            reopensPreviousFile = try await files.run { file.resolvingSymlinksInPath().standardizedFileURL == previousFile }
            guard await isCurrent() else { return }
            if reopensPreviousFile {
                guard await previous.confirmClose(replacing: true), await isCurrent() else { return }
            }
        }
        let child = DocumentSession(options: parent.options, dialogs: parent.dialogs.child(), application: parent.application, role: .isolate, setup: setup)
        opening = child
        defer { opening = nil }
        child.open(file, preparedMaterials: parent.editing?.exportMaterials, newStructure: structure != nil, preparedStructure: structure)
        do {
            await withTaskCancellationHandler {
                await child.waitForOpening()
            } onCancel: {
                Task { @MainActor in child.cancelOpening() }
            }
            guard opening === child, await isCurrent() else { throw CancellationError() }
            guard child.editing != nil else {
                guard let failure = child.openingFailure else { throw CancellationError() }
                throw failure
            }
            if !reopensPreviousFile, let previous, !(await previous.confirmClose(replacing: true)) { throw CancellationError() }
            guard opening === child, await isCurrent() else { throw CancellationError() }
            try preparingPlacement?(child)
            parent.isolatedDocument = child
            isolationSource = origin ?? parent
            isolationReturnsToJigsaw = returnToJigsaw
            application?.jigsaw.shown = false
            isolatedActive = true
            jigsawActive = false
            opening = nil
            if preparingPlacement != nil {
                origin?.templateFieldsShown = false
            } else {
                parent.individual.cancel()
            }
            parent.releaseInput(preservingPreview: true)
            active = true
            collectionOpenEntry = nil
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

    func resume(_ document: DocumentSession? = nil, preservingWorkspace: Bool = false) {
        guard let parent, let editor = document ?? editor, editor === parent || documents.contains(where: { $0 === editor }), !busy,
            preservingWorkspace || editor.canNavigateWorkspace
        else { return }
        jigsawActive = editor === parent.jigsawAssemblyDocument
        application?.jigsaw.shown = jigsawActive
        isolatedActive = editor === parent.isolatedDocument
        active = editor !== parent
        if preservingWorkspace { collectionShown = false } else { editor.showScene(preservingPreview: true) }
        editor.editing?.resumePreviewPreparation()
        if !editor.exit.confirmationShown { editor.focusScene?() }
    }

    @discardableResult func returnToDocument() -> DocumentSession? {
        cancelCollectionOpen()
        if jigsawActive {
            application?.jigsaw.cancel()
            application?.jigsawCommandTask?.cancel()
        }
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
        jigsawActive = returningToJigsaw || destination === parent?.jigsawAssemblyDocument
        active = returningToJigsaw || destination != nil && destination !== parent
        application?.jigsaw.shown = jigsawActive
        destination?.showScene(preservingPreview: true)
        destination?.editing?.resumePreviewPreparation()
        return destination
    }

    var placeInDocumentUnavailable: String? {
        if busy { return "Wait for the structure operation to finish" }
        guard let child = activeEditor, child.isIsolatedWorkspace, let destination = isolationReturnDocument else {
            return "Open a structure in Isolate and a destination document first"
        }
        return placeRestriction(from: child, in: destination)
    }

    private func placeRestriction(from child: DocumentSession, in destination: DocumentSession) -> String? {
        guard let source = child.editing, source.structure != nil, let target = destination.editing, destination !== child,
            destination.commandContext == .document, !isolationReturnsToJigsaw
        else { return "Open an editable destination before placing the structure" }
        guard child.canChangeEditorMode, destination.canChangeEditorMode else {
            return "Finish the current operation or close the dialog before placing the structure"
        }
        if source.preview != nil || source.brushModel.strokeActive || source.placement.drawingStructureStroke || source.pendingBrushGestures > 0
            || source.objectModel.dataInput.isDirty
        {
            return "Apply or cancel the structure's current edit before placing it"
        }
        if target.preview != nil || target.brushModel.strokeActive || target.placement.drawingStructureStroke || target.pendingBrushGestures > 0
            || target.objectModel.dataInput.isDirty || destination.entityTransform.hasPlayerPreview
        {
            return "Apply or cancel the destination's current edit before placing the structure"
        }
        return nil
    }

    func placeInDocument() async throws {
        if let reason = placeInDocumentUnavailable { throw WorldError.invalid(reason) }
        guard let child = activeEditor, let destination = isolationReturnDocument, let source = child.editing, let structure = source.structure,
            let target = destination.editing
        else { throw CancellationError() }
        let navigation = destination.workspaceRevision
        let sourceNavigation = child.workspaceRevision
        busy = true
        defer { busy = false }
        let snapshot = await source.document.snapshot()
        let stamp = try await files.runCancellable { check in
            try check()
            let captured = try structure.capture(snapshot)
            let anchor = captured.isEntityOnly ? BlockPosition.zero : BlockPosition(x: captured.size.x / 2, y: 0, z: captured.size.z / 2)
            try check()
            return try StampPlacement.prepareCopy(captured, blocks: true, creatures: true, anchor: anchor)
        }
        let revision = await source.document.revision
        try Task.checkCancellation()
        guard destination.editing === target, activeEditor === child, child.editing === source, isolationReturnDocument === destination,
            destination.workspaceRevision == navigation, child.workspaceRevision == sourceNavigation
        else { throw CancellationError() }
        guard revision == snapshot.revision else {
            throw WorldError.invalid("The structure changed while preparing placement. Try again with the current result.")
        }
        if let reason = placeRestriction(from: child, in: destination) { throw WorldError.invalid(reason) }
        returnToDocument()
        try destination.placeCopy(stamp, blocks: true, creatures: true)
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
        if parent.jigsawAssemblyDocument === editor { parent.jigsawAssemblyDocument = nil }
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
        ZStack {
            if workshop.collectionShown {
                StructureCollectionPanel(session: session)
                    .overlay(alignment: .top) {
                        let opening = document.openingOverWorkspace ?? document
                        if let failure = opening.openingFailure {
                            OpeningFailureNotice(session: document, opening: opening, failure: failure).frame(maxWidth: 480).padding(12)
                        }
                    }
            } else {
                WorkspaceView(session: workshop.activeEditor ?? session)
                    .id(ObjectIdentifier(workshop.activeEditor ?? session))
            }
        }
        .sheet(
            item: Binding(
                get: { session.exit.confirmationShown ? .exit : document.sheet },
                set: { value in
                    if value == nil, session.exit.confirmationShown { session.exit.continueEditing() } else { document.sheet = value }
                })
        ) { sheet in WorkspaceSheetContent(session: sheet == .exit ? session : document, sheet: sheet) }
        .modifier(MinecraftActionArtwork(application: session.application))
        .onChange(of: workshop.collectionShown) { _, _ in updateTitle() }
        .onChange(of: workshop.active) { _, _ in updateTitle() }
        .onChange(of: (workshop.activeEditor ?? session).title, initial: true) { _, _ in updateTitle() }
    }

    private func updateTitle() {
        session.dialogs.window?.title = workshop.collectionShown ? "Structures" : (workshop.activeEditor ?? session).title
    }
}
