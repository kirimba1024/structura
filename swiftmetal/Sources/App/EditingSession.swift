import Foundation
import Observation
import AppKit
import UniformTypeIdentifiers

enum CopyIntent { case copy,move,duplicate,stamp }

@Observable @MainActor final class EditingSession {
    let selectionModel = EditingSelectionModel()
    let brushModel = EditingBrushModel()
    let groundModel = EditingGroundModel()
    let materialModel = EditingMaterialModel()
    let objectModel = EditingObjectModel()
    let statusModel = EditingStatusModel()
    let editHistory = EditingHistory()
    @ObservationIgnored private var historyTask: Task<Void,Never>?
    @ObservationIgnored private var historyOperation: UUID?
    var cornerA: BlockPosition? { selectionModel.selected.a }
    var cornerB: BlockPosition? { selectionModel.selected.b }
    var selectedEntity: WorldEntity? { selectionModel.selected.entity }
    var preview: EditProposal? { didSet { updatePreviewGeometry() } }
    var virtualStructure: VirtualStructure?
    var entityShapes: EntityShapeCache?
    let blockTransform = BlockTransformSession()
    let placement: PlacementSession
    var isStamping: Bool { placement.isStamping }
    var previewDetail = ""
    var presentedPreview: PreviewPresentation?
    var previewShape: EntityShape? { presentedPreview?.shape }
    var sceneEntity: WorldEntity? { presentedPreview?.proposal.displayedEntity ?? selectedEntity }
    var sceneEntityShape: EntityShape? { presentedPreview?.shape ?? (presentedPreview == nil ? selectionModel.selectedShape : nil) }
    var sceneEntityBox: OutlineBox? {
        if let shape = sceneEntityShape { return OutlineBox(lower: shape.lower,upper: shape.upper) }
        return sceneEntity.flatMap(EntityBounds.box).map { OutlineBox(lower: $0.lower,upper: $0.upper) }
    }
    let previewWork = LatestTask()
    var previewTicket: UInt64 { previewWork.generation }
    let previewPool = WorkPool(name: "Selection preview",count: 1,priority: .interactive)
    let showPreview: @Sendable (PreviewGeometry?,UInt64) async throws -> RenderPreview?
    var busy: Bool { operations.busy || historyTask != nil }
    var fileBusy: Bool { operations.fileBusy }
    var retired: Bool { operations.retired }
    func chooseMaterial(_ name: String) { materialModel.blockIdentifier = name }
    var exportMaterials: MaterialLibrary? { didSet { projections.materials = exportMaterials } }
    var fragments: [FragmentItem] = []
    var fragmentName = "Selection"
    var fragmentTags = ""
    var clipboardAnchor = BlockPosition.zero
    @ObservationIgnored var entityInspection: (request: SelectionRequest,revision: UInt64)?
    @ObservationIgnored var blockInspection: (point: BlockPosition,revision: UInt64)?
    @ObservationIgnored var pendingNBTDraft: NBTDraftSession.Draft?
    var hasUnsavedChanges: Bool { statusModel.isDirty || objectModel.drafts.isDirty || newStructureDirectory != nil }
    private(set) var documentRevision: UInt64 = 0
    @ObservationIgnored private(set) var documentBounds: BlockSelection?
    let height: WorldHeight
    let worldDataVersion: Int?
    var usesTerrainBrush: Bool { brushModel.pointerTool == .paint && brushModel.brushOperation != .paint }
    var brushSettings: BrushSettings {
        usesTerrainBrush ? BrushSettings(radius: brushModel.brushRadius,shape: brushModel.terrainShape,axis: .y,height: 1)
            : BrushSettings(radius: brushModel.brushRadius,shape: brushModel.brushShape,axis: brushModel.brushAxis,height: brushModel.brushHeight)
    }
    @ObservationIgnored var stroke: BrushStroke?
    @ObservationIgnored var strokeTool: PointerTool = .paint
    @ObservationIgnored var strokeTerrain: TerrainBrushSettings?
    @ObservationIgnored var strokeReleased = false
    @ObservationIgnored let strokeInput = InputQueue<BlockRay>()
    @ObservationIgnored var issues: IssueLog?
    private(set) var clipboard: BlockClipboard?
    var selectedCells: Set<BlockPosition>? {
        get { selectionModel.selected.cells }
        set { selectionModel.selected.cells = newValue }
    }
    var keepPlacing = false
    var transformAxis: BlockAxis = .y
    var repeatCount = 1
    var stepX = 0
    var stepY = 0
    var stepZ = 0
    var structure: StructureSource?
    var newStructureDirectory: URL?
    @ObservationIgnored var savedStructure: (@MainActor (StructureSource) -> Void)?
    @ObservationIgnored var reviewDrafts: @MainActor () -> Void = {}
    let allowedStates: [String: [String: Set<String>]]
    let preferences: WorkspacePreferences
    @ObservationIgnored let dialogs: WindowDialogs
    let files = WorkPool(name: "Editor files",count: 1)
    let document: WorldDocument
    let search: ObjectSearchSession
    let projections: ProjectionSession
    let changed: @Sendable (DocumentChange) async -> Void
    private let operations: EditingOperations
    @ObservationIgnored private var clipboardTicket = 0
    private var operation: UUID? { operations.active?.id }
    var preparing: Bool { operations.preparing }

    init(document: WorldDocument,structure: StructureSource? = nil,allowedStates: [String: [String: Set<String>]] = [:],preferences: WorkspacePreferences = WorkspacePreferences(),height: WorldHeight = .overworld,worldDataVersion: Int? = nil,dialogs: WindowDialogs = WindowDialogs(),showPreview: @escaping @Sendable (PreviewGeometry?,UInt64) async throws -> RenderPreview? = { _,_ in nil },changed: @escaping @Sendable (DocumentChange) async -> Void) {
        self.document = document; self.changed = changed; self.structure = structure; self.allowedStates = allowedStates; self.showPreview = showPreview
        self.height = height
        self.worldDataVersion = worldDataVersion
        self.dialogs = dialogs
        self.preferences = preferences; materialModel.recentMaterials = preferences.recentMaterials
        let operations = EditingOperations(document: document)
        self.operations = operations
        placement = PlacementSession(document: document,operations: operations)
        search = ObjectSearchSession(document: document)
        projections = ProjectionSession(document: document,preferences: preferences)
        placement.hintChanged = { [weak self] in self?.updatePreviewGeometry() }
        selectionModel.changed = { [weak self] in self?.selectionChanged() }
    }
    var canCancel: Bool { !busy || operation != nil || historyTask != nil }
    var selection: BlockSelection? { cornerA.map { BlockSelection($0,cornerB ?? $0) } }
    var selectionRequest: SelectionRequest? { selectionModel.request }
    var selectedEntityBox: OutlineBox? { selectedEntity.flatMap(EntityBounds.box).map { OutlineBox(lower: $0.lower,upper: $0.upper) } }
    var selectionSummary: String { selectedEntity.map { "Selected \(ObjectNames.label($0))" } ?? selection?.description ?? "No selection" }
    var overlay: SelectionOverlay? {
        let proposal = presentedPreview?.proposal
        guard let selection = proposal?.extent ?? selection else { return nil }
        return SelectionOverlay(selection: selection,preview: proposal != nil,erase: proposal?.erase == true,
                                brush: proposal?.brush == true,showsBounds: proposal?.showsBlockBounds ?? (selectedEntity == nil),box: proposal == nil ? selectedEntityBox : nil)
    }

    func refreshStatus(searching addresses: Set<ColumnAddress> = []) async {
        let presentation = await document.presentation()
        guard let revision = acceptPresentation(presentation) else { return }
        if let selectedEntity,let identity = EntityIdentity(selectedEntity.data),
           let current = presentation.view.entities.values.joined().first(where: { EntityIdentity($0.data) == identity }),
           let point = try? EntityTree.block(current.data) {
            assignSelection(a: point,b: point,entity: current)
            return
        }
        await refreshSelectedEntity(revision: revision,searching: addresses)
    }

    private func acceptPresentation(_ presentation: DocumentPresentation) -> UInt64? {
        let state = presentation.status
        guard !operations.retired,state.revision >= documentRevision else { return nil }
        documentRevision = state.revision
        editHistory.reconcile(presentation.history)
        updateHistoryStatus()
        statusModel.isDirty = state.isDirty
        documentBounds = presentation.bounds
        search.documentChanged(revision: state.revision)
        projections.documentChanged(presentation.view)
        return state.revision
    }

    private func refreshSelectedEntity(revision: UInt64,searching addresses: Set<ColumnAddress>) async {
        guard let target = selectedEntity.map(SelectionEntity.init),let point = try? EntityTree.block(target.value.data) else { return }
        for address in [point.column]+addresses.subtracting([point.column]).sorted() {
            let column = try? await document.column(address)
            guard !operations.retired,documentRevision == revision,selectedEntity == target.value else { return }
            if let current = column?.entities.first(where: { value in
                EntityIdentity(target.value.data).map { EntityIdentity(value.data) == $0 } ?? (value == target.value)
            }) {
                if current != target.value,let point = try? EntityTree.block(current.data) { assignSelection(a: point,b: point,entity: current) }
                return
            }
        }
        assignSelection(a: nil,b: nil)
    }

    private func selectionChanged() {
        virtualStructure = nil
        projections.update(selectionRequest)
        selectionModel.updateInformation(document: document,shapes: entityShapes)
    }

    func setPlacement(blocks: Bool? = nil,creatures: Bool? = nil) {
        guard placement.setContents(blocks: blocks,creatures: creatures) else { return }
        if var plan = preview?.placement {
            plan.blocks = placement.blocks; plan.creatures = placement.creatures; preview = .placement(plan)
        }
    }

    func assignSelection(a: BlockPosition?,b: BlockPosition?,entity: WorldEntity? = nil) {
        selectionModel.selected = EditingSelectionState(a: a,b: b,entity: entity)
    }

    func resetBlockInspection() {
        objectModel.showsInventory = false
        blockInspection = nil; entityInspection = nil; pendingNBTDraft = nil
        objectModel.inspectedState = ""; objectModel.inspectedObject = false
        objectModel.drafts.deactivate()
    }

    func propose(erase: Bool,replace: Bool = false) {
        guard selectedEntity == nil else { statusModel.message = "Select blocks to fill, replace or erase; open Objects to edit entity data"; return }
        guard !busy, let selection else { return }
        do {
            try selection.validateEdit()
            selectionModel.picking.cancel()
            let chosen = materialModel.blockIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            let state = erase ? BlockState.air : try BlockCatalog.resolve(chosen)
            if !erase {
                materialModel.recentMaterials = Array(([state.identifier]+materialModel.recentMaterials.filter { $0 != state.identifier }).prefix(12))
                preferences.recentMaterials = materialModel.recentMaterials
            }
            let proposal = try EditProposal.edit(RegionEdit(selection: selection,state: state,matching: replace ? try BlockCatalog.resolve(materialModel.replaceIdentifier) : nil,shape: selectionModel.shape,
                predicate: BlockExpression.predicate(materialModel.filterExpression),pattern: erase ? nil : BlockExpression.pattern(materialModel.mixture,seed: UInt64(bitPattern: Int64(materialModel.mixtureSeed)),gradient: BlockAxis(rawValue: materialModel.gradient)),cells: selectedCells,thickness: selectionModel.thickness))
            _ = try proposal.validatedEdits()
            placement.stopStamping()
            preview = proposal
            statusModel.message = "\(proposal.label) \(selection.volume.formatted()) blocks · Apply to accept, Cancel to keep the world"
        } catch { fail(error) }
    }

    func apply() {
        guard let preview, !busy,!brushModel.strokeActive else { return }
        guard submit(preview,immediately: true) else { return }
        let retainedStamp = placement.stamp
        placement.stopStamping()
        placement.freezePlacement()
        if let retainedStamp { placement.stamp = retainedStamp }
    }

    @discardableResult func submit(_ proposal: EditProposal,immediately: Bool) -> Bool {
        guard !busy,!brushModel.strokeActive else { return false }
        do {
            let edits = try proposal.validatedEdits()
            if immediately {
                commit(proposal,edits: edits)
            } else {
                preview = proposal
                statusModel.message = "\(proposal.label) · Apply to accept, Cancel to keep the original"
            }
            return true
        } catch { fail(error); return false }
    }

    private func commit(_ proposal: EditProposal,edits: [RegionEdit]) {
        switch proposal {
        case .growStructure(let selection):
            perform(label: proposal.label) { document,id in try await document.growStructure(to: selection,id: id) }
        case .createColumns(let selection):
            perform(label: proposal.label) { document,id in try await document.createColumns(selection,id: id) }
        case .recovery(let recovery,let file):
            let files = files
            perform(label: proposal.label) { document,id in
                let change = try await document.recover(recovery,id: id)
                let archived = (try? await files.run { try PreservedDrafts.markRecovered(file); return true }) ?? false
                if !archived { return DocumentChange(view: change.view,affected: change.affected,changedBlocks: change.changedBlocks,label: "Recovered; preserved draft could not be archived") }
                return change
            }
        case .entity(let plan):
            let draft = pendingNBTDraft
            pendingNBTDraft = nil
            perform(label: proposal.label,selecting: plan.after,accepting: draft) { document,id in try await document.edit(edits,label: proposal.label,id: id) }
        case .placement(let plan):
            let retained = keepPlacing && proposal.placement?.source == nil && proposal.isPlacement ? proposal : nil
            let entity = proposal.displayedEntity
            perform(label: proposal.label,retaining: retained,selecting: entity,selectingBlocks: entity == nil ? plan.selection : nil) { document,id in try await document.edit(edits,label: proposal.label,id: id) }
        case .edit:
            let draft = pendingNBTDraft
            pendingNBTDraft = nil
            perform(label: proposal.label,accepting: draft) { document,id in try await document.edit(edits,label: proposal.label,id: id) }
        }
    }
    var playerPreview = false
    var canNavigateHistory: Bool { !busy && preview == nil && !playerPreview && !brushModel.strokeActive && !placement.reading }

    func undo() { navigateHistory(offset: -1) }
    func redo() { navigateHistory(offset: 1) }

    func restoreHistory(to index: Int) {
        navigateHistory(target: index)
    }

    private func navigateHistory(target: Int? = nil,offset: Int = 0) {
        guard canNavigateHistory,historyTask == nil else { return }
        selectionModel.picking.cancel()
        placement.freezeStamping(); placement.freezePlacement(); blockTransform.cancel()
        let id = UUID(); historyOperation = id
        historyTask = Task { [self] in
            defer { historyTask = nil; historyOperation = nil; updateHistoryStatus() }
            do {
                try Task.checkCancellation()
                await refreshStatus()
                try Task.checkCancellation()
                let index = target ?? editHistory.cursor+offset
                try await editHistory.travel(to: index,document: document,id: id) { [self] change in
                    await refreshStatus(searching: change.affected)
                    await changed(change)
                }
                await refreshStatus()
                statusModel.message = "History updated · \(hasUnsavedChanges ? "Unsaved changes" : "No unsaved changes")"
            } catch is CancellationError { statusModel.message = "History navigation cancelled" }
            catch { fail(error) }
        }
    }

    func updateHistoryStatus() {
        statusModel.canUndo = editHistory.canUndo; statusModel.canRedo = editHistory.canRedo
        statusModel.history = editHistory.presentation
    }

    func cancel() {
        pendingNBTDraft = nil
        if let historyTask,let historyOperation {
            historyTask.cancel()
            Task { _ = await document.cancel(historyOperation) }
            statusModel.message = "Cancelling history navigation…"
            return
        }
        blockTransform.cancel()
        let wasStamping = isStamping
        placement.stopStamping()
        if brushModel.strokeActive { cancelStroke() }
        else if preparing {
            operations.cancelPreparation()
            statusModel.message = "Cancelling…"
        } else if let operation {
            Task {
                let cancelled = await operations.cancel(operation)
                if self.operation == operation { statusModel.message = cancelled ? "Cancelling…" : "Accepting the change; Undo will reverse it" }
            }
        } else if busy { statusModel.message = "Finishing the file operation…" }
        else { placement.freezePlacement(); preview = nil; selectionModel.picking.cancel(); statusModel.message = wasStamping ? "Duplication stopped" : "Preview cancelled" }
    }

    func copy(_ intent: CopyIntent = .copy) {
        let move = intent == .move,place = intent == .duplicate || intent == .stamp,stamping = intent == .stamp
        if let virtualStructure {
            retainClipboard(virtualStructure.value)
            if place { paste(stamping: stamping,followCursor: true) }
            else { statusModel.message = "Virtual structure copied · choose a destination, then Paste or Duplicate" }
            return
        }
        guard !busy, let selection,let request = selectionRequest else { return }
        placement.stopStamping(); placement.freezePlacement()
        clipboardTicket += 1; let ticket = clipboardTicket, shape = selectionModel.shape, cells = selectedCells, thickness = selectionModel.thickness
        let files = files
        prepareAction("Copy") { document,id in
            let raw = request.entity == nil ? try await document.copy(selection,id: id) : try await document.readSelection(request).value
            return try await files.run {
                let value = request.entity == nil ? try raw.filtered(in: selection,shape: shape,cells: cells,thickness: thickness) : raw
                return (value,move ? value.positions(at: selection.lower) : nil)
            }
        } receive: { value,sourceCells in
            guard ticket == self.clipboardTicket else { return }
            self.clipboard = value
            self.clipboardAnchor = BlockPosition.zero
            self.preview = nil
            self.placement.followsCursor = move || place
            if move {
                self.preview = .placement(PlacementPlan(clipboard: value,origin: selection.lower,
                    source: SelectionRequest(selection: selection,cells: sourceCells,entity: request.entity),blocks: request.entity == nil && self.placement.blocks,creatures: self.placement.creatures))
            }
            if place { try self.preparePlacement(stamping: stamping,followCursor: true) }
            if !place { self.statusModel.message = move ? "Move the preview, click to fix its position, then Apply" : request.entity == nil ? "Copied blocks, block entities and creatures" : "Copied the selected entity" }
        }
    }

    func paste(stamping: Bool = false,followCursor: Bool = true) {
        guard !busy,clipboard != nil else { return }
        do { try preparePlacement(stamping: stamping,followCursor: followCursor) }
        catch { fail(error) }
    }

    private func preparePlacement(stamping: Bool,followCursor: Bool) throws {
        guard let clipboard else { return }
        let point = cornerA ?? virtualStructure?.origin ?? BlockPosition.zero
        let origin = point-clipboardAnchor
        let predicate = try BlockExpression.predicate(materialModel.filterExpression)
        if stamping {
            let stamp = StampPlacement(clipboard: clipboard,anchor: clipboardAnchor,predicate: predicate,includeAir: materialModel.includeAir)
            _ = try stamp.edit(at: origin,blocks: placement.blocks,creatures: placement.creatures)
            placement.stopStamping(); placement.freezePlacement(); selectionModel.picking.cancel()
            preview = nil
            placement.stamp = stamp
            self.placement.spacing = max(1,max(clipboard.size.x,clipboard.size.z))
            statusModel.message = brushModel.applyImmediately ? "Click or drag to duplicate · Undo reverses each copy" : "Click to preview a copy · Apply or Cancel"
        } else {
            let proposal = EditProposal.placement(PlacementPlan(clipboard: clipboard,origin: origin,
                predicate: predicate,includeAir: materialModel.includeAir,repeatCount: repeatCount,step: SIMD3(stepX,stepY,stepZ),blocks: placement.blocks,creatures: placement.creatures))
            _ = try proposal.validatedEdits()
            placement.stopStamping(); placement.freezePlacement()
            preview = proposal
            placement.followsCursor = followCursor
            blockTransform.cancel()
            statusModel.message = "Move the preview, click to fix its position, then Apply"
        }
        brushModel.pointerTool = .select
    }

    @discardableResult func movePreview(to point: BlockPosition) -> Bool {
        guard !busy,var plan = preview?.placement else { return false }
        do {
            plan.origin = point
            let moved = EditProposal.placement(plan)
            _ = try moved.validatedEdits()
            blockTransform.relocate(plan)
            preview = moved
            return true
        } catch { fail(error); return false }
    }

    func transform(mirror: Bool) {
        guard !busy,let value = placement.stamp?.clipboard ?? preview?.placement?.clipboard ?? clipboard else { return }
        placement.freezeStamping()
        let transform = BlockTransform(axis: transformAxis,mirror: mirror),allowed = allowedStates,files = files
        let originalAnchor = clipboardAnchor
        prepareAction("Transform") { _,_ in
            try await files.run { try value.transformed(transform,allowed: allowed) }
        } receive: { result in
            let anchor = transform.point(originalAnchor,size: value.size)
            if var plan = self.preview?.placement {
                let point = plan.origin
                let origin = point+originalAnchor-anchor
                plan.clipboard = result
                plan.origin = origin
                let current = EditProposal.placement(plan)
                _ = try current.validatedEdits()
                self.preview = current
            }
            let stamping = self.placement.stamp
            self.clipboard = result
            if let virtual = self.virtualStructure { self.showVirtual(result,name: virtual.name,origin: virtual.origin) }
            if var placement = stamping {
                placement.clipboard = result; placement.anchor = anchor
                self.placement.stamp = placement
            }
            self.clipboardAnchor = anchor
            self.statusModel.message = self.isStamping ? (self.brushModel.applyImmediately ? "Clipboard transformed · click to duplicate" : "Clipboard transformed · click to preview a copy") : "Clipboard transformed · Apply to accept the placement"
        }
    }

    func selectConnected(planar: Bool) {
        guard !busy,let selection,let start = cornerA else { return }
        let plane = planar ? transformAxis : nil,files = files
        prepareAction("Select connected") { document,id in
            let value = try await document.copy(selection,id: id)
            return try await files.runCancellable { check in try value.connected(from: start,in: selection,plane: plane,check: check) }
        } receive: { cells in
            self.selectedCells = cells
            self.preview = nil
            self.statusModel.message = "Selected \(cells.count.formatted()) connected blocks inside the box"
        }
    }

    func sampleBlock() {
        guard !busy,let p = cornerA else { return }
        prepareAction("Sample material") { document,id in
            try await Self.material(at: p,document: document,id: id)
        } receive: { state in
            self.adoptMaterial(state)
        }
    }

    func pickMaterial(_ ray: BlockRay) {
        prepareAction("Pick material") { document,id in
            guard let point = try await ray.pick(read: { try await document.column($0) }) else { throw WorldError.invalid("No block within 512 blocks; move closer") }
            return try await Self.material(at: point,document: document,id: id)
        } receive: { state in
            self.adoptMaterial(state)
        }
    }

    nonisolated private static func material(at p: BlockPosition,document: WorldDocument,id: UUID) async throws -> BlockState {
        let value = try await document.copy(BlockSelection(p,p),id: id)
        guard let state = value.state(BlockPosition.zero),!state.isOmitted else { throw WorldError.invalid("This cell is omitted from the structure") }
        return state
    }

    private func adoptMaterial(_ state: BlockState) {
        materialModel.blockIdentifier = state.identifier
        statusModel.message = "Material: \(state.identifier)"
    }

    func nudge(_ axis: BlockAxis,amount: Int) {
        guard !busy else { return }
        let p = preview?.selection.lower ?? selection?.lower
        guard let p else { return }
        var delta = SIMD3<Int>.zero; delta[axis.index] = amount
        let target = BlockPosition(x: p.x+delta.x,y: p.y+delta.y,z: p.z+delta.z)
        if preview?.isPlacement == true { movePreview(to: target); return }
        guard let selection else { return }
        let high = BlockPosition(x: selection.upper.x+delta.x,y: selection.upper.y+delta.y,z: selection.upper.z+delta.z)
        do {
            try BlockSelection(target,high).validateEdit()
            select(BlockSelection(target,high))
        } catch { fail(error) }
    }

    func importStructure() {
        guard !busy else { return }
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = false
        panel.allowedContentTypes = StructureFormat.extensions.compactMap { UTType(filenameExtension: $0) }
        Task {
            guard !operations.retired else { return }
            guard await dialogs.response(to: panel) == .OK,let file = panel.url,!operations.retired,!Task.isCancelled else { return }
            clipboardTicket += 1; let ticket = clipboardTicket
            fileAction("Reading structure…") {
                let value = try await self.files.run { try StructureFormat.read(file) }
                guard ticket == self.clipboardTicket else { return }
                self.showVirtual(value,name: file.deletingPathExtension().lastPathComponent)
                self.statusModel.fileMessage = "Imported virtual structure · choose a destination and Paste"
            }
        }
    }

    func exportStructure() {
        guard !busy, let clipboard else { return }
        chooseStructureFile(virtualStructure?.name ?? "Clipboard",sparse: clipboard.indices.contains(BlockClipboard.omitted)) { file in
            try await self.files.run { try StructureFormat.write(clipboard,to: file) }
            self.statusModel.fileMessage = "Clipboard exported as \(file.lastPathComponent)"
        }
    }

    func exportSelection() {
        if virtualStructure != nil { exportStructure(); return }
        guard !busy,let request = selectionRequest else { return }
        Task {
            await selectionModel.information.wait()
            guard selectionRequest == request,!operations.retired else { return }
        chooseStructureFile(selectionFileName,sparse: request.shape != .box || request.cells != nil) { file in
            let capture = try await self.document.readSelection(request)
            try await self.files.run { try StructureFormat.write(capture.value,to: file) }
            self.statusModel.fileMessage = "Selection exported as \(file.lastPathComponent)"
        }
        }
    }

    private func chooseStructureFile(_ name: String,sparse: Bool,write: @escaping @MainActor (URL) async throws -> Void) {
        guard !operations.retired else { return }
        FormatSavePanel.begin(dialogs: dialogs,name: name,formats: SaveFormat.structures,memory: .structure,preferences: preferences,preferred: sparse ? "nbt" : nil,
                              message: sparse ? "This shape leaves gaps; .nbt, .snbt and .mcstructure keep them as untouched space." : "Blocks, block entities and creatures are saved.") { [weak self] file in
            self?.fileAction("Writing structure…") { try await write(file) }
        }
    }

    func recoverPreserved(_ item: PreservedDraft,choice: RecoveryChoice = .requireAgreement) {
        guard !busy else { return }
        fileAction("Reading preserved edits…") {
            let archive = try await self.files.run { try PreservedDrafts.load(item.file) }
            let recovery = try await self.document.recoveryPlan(from: archive,choice: choice)
            self.acceptProposal(.recovery(recovery,file: item.file))
            let conflict = recovery.conflicts.total == 0 ? "No conflicts." : "\(recovery.conflicts.blocks) block conflicts, \(recovery.conflicts.creatures) creature conflicts · \(choice.rawValue)."
            let growth = recovery.growth.map { " \($0.created.count) new chunks\($0.extent == nil ? "" : " and expanded structure bounds")." } ?? ""
            self.statusModel.fileMessage = "Edits kept \(item.date.formatted(date: .abbreviated,time: .shortened)) are ready. \(conflict)\(growth) Apply rechecks changed values; Undo reverses the whole recovery."
        }
    }

    func selectDocument() {
        guard !busy,let bounds = documentBounds else { return }
        select(bounds)
        statusModel.message = "Selected the whole structure"
    }

    func retainClipboard(_ value: BlockClipboard?) { placement.stopStamping(); clipboard = value; clipboardAnchor = BlockPosition.zero }

    func fail(_ error: Error,_ context: String? = nil) {
        let text = context.map { "\($0): \(error.localizedDescription)" } ?? error.localizedDescription
        statusModel.message = text; issues?.report(text,code: error is WorldError ? "operation.rejected" : "operation.failed",operation: operations.diagnosticID)
    }

    func fileAction(_ text: String,work: @escaping @MainActor () async throws -> Void) {
        guard !busy,!fileBusy else { return }
        statusModel.fileMessage = text
        let started = issues?.enabled == true ? ProcessInfo.processInfo.systemUptime : 0
        operations.startFile(diagnostics: issues?.enabled == true,work: work) { [self] error in
            if let error {
                if error is CancellationError { statusModel.fileMessage = "File operation cancelled"; issues?.action(text,status: "Cancelled",started: started,details: ["operation_id": operations.diagnosticID ?? ""]) }
                else {
                    statusModel.fileMessage = error.localizedDescription
                    issues?.report("\(text.replacingOccurrences(of: "…",with: "")) failed: \(statusModel.fileMessage)",code: "file.failed",operation: operations.diagnosticID)
                    issues?.action(text,status: "Failed",started: started,details: ["operation_id": operations.diagnosticID ?? "","error": statusModel.fileMessage])
                }
            } else { issues?.action(text,status: "Done",started: started,details: ["operation_id": operations.diagnosticID ?? ""]) }
        }
    }

    func perform(label: String? = nil,retaining retained: EditProposal? = nil,selecting entity: WorldEntity? = nil,selectingBlocks blocks: BlockSelection? = nil,accepting draft: NBTDraftSession.Draft? = nil,_ work: @escaping @Sendable (WorldDocument,UUID) async throws -> DocumentChange) {
        guard !busy else { return }
        selectionModel.picking.cancel()
        statusModel.message = "Reading the required blocks…"
        let label = label ?? preview?.label ?? "Edit"
        let started = issues?.enabled == true ? ProcessInfo.processInfo.systemUptime : 0
        let region = issues?.enabled == true ? selection.map { "\($0.lower.x),\($0.lower.y),\($0.lower.z):\($0.upper.x),\($0.upper.y),\($0.upper.z)" } ?? "" : ""
        let previewWork = previewWork
        operations.start(kind: .change,work: { document,id in
            await previewWork.wait()
            try Task.checkCancellation()
            return try await work(document,id)
        }) { [self] result in
            switch result {
            case .success(let change):
                if let draft { objectModel.drafts.accept(draft) }
                let shape = presentedPreview?.shape
                await changed(change)
                preview = retained
                if let entity,let point = try? EntityTree.block(entity.data) {
                    assignSelection(a: point,b: point,entity: entity)
                    selectionModel.selectedShape = shape
                }
                else if let blocks { assignSelection(a: blocks.lower,b: blocks.upper) }
                if retained != nil { placement.followsCursor = true }
                await refreshStatus(searching: change.affected)
                if let selection,selectedEntity == nil,change.affected.contains(selection.lower.column) {
                    selectionModel.updateInformation(document: document,shapes: entityShapes)
                }
                statusModel.message = "\(change.label) · \(change.changedBlocks.formatted()) blocks · \(statusModel.isDirty ? "Unsaved changes" : "No unsaved changes")"
                issues?.action(change.label,status: "Done",started: started,details: ["operation_id": operations.diagnosticID ?? "","blocks": String(change.changedBlocks),"revision": String(change.revision),"selection": region])
            case .failure(let error):
                if error is CancellationError {
                    statusModel.message = "Cancelled; no blocks changed"
                    issues?.action(label,status: "Cancelled",started: started,details: ["operation_id": operations.diagnosticID ?? ""])
                } else {
                    fail(error)
                    issues?.action(label,status: "Failed",started: started,details: ["operation_id": operations.diagnosticID ?? "","error": error.localizedDescription,"selection": region])
                }
                await refreshStatus()
            }
        }
    }

    func finish(persistSelection: Bool = true) async {
        placement.stop()
        cancelStroke()
        selectionModel.picking.cancel()
        if persistSelection { await settleCurrentAction() }
        else { await settleAcceptedChanges() }
        search.cancel()
        projections.cancel()
        previewWork.cancel()
        if persistSelection { _ = try? await showPreview(nil,previewTicket) }
        else {
            let showPreview = showPreview,ticket = previewTicket
            Task { _ = try? await showPreview(nil,ticket) }
        }
        guard persistSelection else { return }
        do { try await document.persistSelection(selection) }
        catch { statusModel.fileMessage = "Selection recovery was not saved: \(error.localizedDescription)" }
    }

    func waitForAction() async { await operations.waitForAction(); await historyTask?.value }

    func pauseBackgroundWork() {
        blockTransform.freeze()
        placement.freezePlacement(); placement.freezeStamping()
        selectionModel.information.cancel()
        selectionModel.picking.cancel()
        search.cancel()
        projections.cancel()
        previewWork.cancel()
        operations.cancelPreparation()
    }

    func cancelBackgroundWork() {
        blockTransform.cancel(); placement.stop()
        pauseBackgroundWork()
    }

    func settleAcceptedChanges() async {
        await historyTask?.value
        await operations.settleAcceptedChanges(waitForSave: statusModel.saveProgress != nil && statusModel.saveProgress?.snapshot.outcome == nil)
    }

    func settleCurrentAction() async {
        await historyTask?.value
        await operations.settle()
    }

    func retire() { objectModel.drafts.cancelInput(); historyTask?.cancel(); operations.retire(); dialogs.cancel(); cancelBackgroundWork() }

    func acceptProposal(_ proposal: EditProposal) {
        if submit(proposal,immediately: false) { placement.stopStamping() }
    }

    func prepareProposal(_ label: String,work: @escaping @Sendable (BlockClipboard,@Sendable () throws -> Void) throws -> EditProposal) {
        prepareClipboard(label,work: work,receive: acceptProposal)
    }

    func prepareClipboard<Value: Sendable>(_ label: String,region: BlockSelection? = nil,work: @escaping @Sendable (BlockClipboard,@Sendable () throws -> Void) throws -> Value,receive: @escaping @MainActor (Value) throws -> Void) {
        guard !busy,let area = region ?? selection else { return }
        let files = files
        prepareAction(label,work: { document,id in
            let value = try await document.copy(area,id: id)
            return try await files.runCancellable { check in try work(value,check) }
        },receive: receive)
    }

    func prepareAction<Value: Sendable>(_ label: String,work: @escaping @Sendable (WorldDocument,UUID) async throws -> Value,receive: @escaping @MainActor (Value) throws -> Void) {
        guard !busy else { return }
        selectionModel.picking.cancel()
        statusModel.message = "\(label)…"
        operations.start(kind: .preparation,work: work) { [self] result in
            do { try receive(result.get()) }
            catch is CancellationError { statusModel.message = "\(label) cancelled" }
            catch { fail(error,label) }
        }
    }
}
