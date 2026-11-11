import Analysis
import Assets
import Concurrency
import DataEditing
import Diagnostics
import Document
import Formats
import Foundation
import Inspection
import Meshing
import Observation
import Rendering
import Streaming
import Voxel
import WorldFiles
import WorldModel

package enum CopyIntent { case copy, move, duplicate, stamp }

@Observable @MainActor package final class EditingSession {
    package let selectionModel = EditingSelectionModel()
    package let brushModel = EditingBrushModel()
    package let groundModel = EditingGroundModel()
    package let materialModel = EditingMaterialModel()
    package let objectModel = EditingObjectModel()
    package let statusModel = EditingStatusModel()
    package let editHistory = EditingHistory()
    package let historyInspectionWork = LatestTask()
    package var inspectedHistoryEntry: HistoryEntry?
    package var historyInspection: HistoryInspectionPresentation?
    package var historyInspectionDetail = ""
    @ObservationIgnored private var historyTask: Task<Void, Never>?
    @ObservationIgnored private var previewCleanup: Task<Void, Never>?
    private var historyOperation: UUID?
    package var cornerA: BlockPosition? { selectionModel.selected.a }
    package var cornerB: BlockPosition? { selectionModel.selected.b }
    package var selectedEntity: WorldEntity? { selectionModel.selected.entity }
    package var preview: EditProposal? {
        didSet {
            if preview == nil {
                if !blockTransform.publishing { blockTransform.cancel() }
                pendingNBTDraft = nil
                if !brushModel.strokeActive, !preparing { terrainStrokeOutline = nil }
            }
            updatePreviewGeometry()
        }
    }
    package var virtualStructure: VirtualStructure?
    package var entityShapes: EntityShapeCache?
    package let blockTransform = BlockTransformSession()
    package let placement: PlacementSession
    package var isStamping: Bool { placement.isStamping }
    package var paintClipboard: BlockClipboard? { placement.stamp?.clipboard }
    package var previewDetail = ""
    package var previewFailure: String?
    package private(set) var presentedPreview: PreviewPresentation?
    func presentPreview(_ presentation: PreviewPresentation?) {
        presentedPreview = presentation
        if presentedPreview != nil { terrainStrokeOutline = nil }
        if let entity = presentedPreview?.proposal.displayedEntity {
            projections.showEntity(entity)
        } else if let presentedPreview, let inspection = presentedPreview.inspection {
            projections.showVirtual(inspection, at: presentedPreview.proposal.extent.lower, reveal: false)
        } else if presentedPreview == nil {
            projections.update(selectionRequest)
        }
    }
    package var previewShape: EntityShape? { presentedPreview?.shape }
    package var sceneEntity: WorldEntity? {
        if let presentedPreview { return presentedPreview.proposal.displayedEntity }
        return isStamping || preview?.isPlacement == true ? nil : selectedEntity
    }
    package var sceneEntityShape: EntityShape? {
        presentedPreview?.shape ?? (presentedPreview == nil && !isStamping && preview?.isPlacement != true ? selectionModel.selectedShape : nil)
    }
    package var sceneEntityBox: OutlineBox? {
        if let shape = sceneEntityShape { return OutlineBox(lower: shape.lower, upper: shape.upper) }
        return sceneEntity.flatMap(EntityBounds.box).map { OutlineBox(lower: $0.lower, upper: $0.upper) }
    }
    package let previewWork = LatestTask()
    @ObservationIgnored package let placementBodyWork = LatestTask()
    @ObservationIgnored package var placementBody: PlacementBodyState?
    @ObservationIgnored package var previewGeneration: UInt64 = 0
    package let rotationWork = LatestTask()
    package var rotationAxes: Set<BlockAxis> = []
    @ObservationIgnored package var rotationTarget: SelectionRequest?
    @ObservationIgnored package var rotationRevision: UInt64?
    package var previewTicket: UInt64 { previewWork.generation }
    package let previewPool: WorkPool
    package let showPreview: @Sendable (PreviewGeometry?) async throws -> RenderPreview?
    package let acceptPreview: @Sendable (RenderPreview, DocumentChange, Bool) async -> Void
    package let acceptBounds: @Sendable ([BlockSelection], DocumentChange, Bool) async -> Void
    package var busy: Bool { operations.busy || historyOperation != nil }
    package var fileBusy: Bool { operations.fileBusy }
    package var preparingFile: Bool { operations.preparingFile }
    package var hasAcceptedWrites: Bool { operations.hasAcceptedWrites }
    package func waitForAcceptedWrites() async { await operations.waitForAcceptedWrites() }
    package var retired: Bool { operations.retired }
    package func chooseMaterial(_ name: String) {
        materialModel.blockIdentifier = name
        hoverBrush(at: brushHoverPoint, surface: brushHoverSurface)
    }
    package let brushHoverWork = LatestTask()
    @ObservationIgnored package var brushHoverPoint: BlockPosition?
    @ObservationIgnored package var brushHoverSurface: SurfacePlacement.Surface?
    @ObservationIgnored package var brushHoverKey: BrushHoverKey?
    package var exportMaterials: MaterialLibrary? {
        didSet {
            projections.materials = exportMaterials
            roomProjections?.materials = exportMaterials
        }
    }
    package var fragments: [FragmentItem] = []
    package var fragmentName = "Selection"
    package var fragmentTags = ""
    package var clipboardAnchor = BlockPosition.zero
    @ObservationIgnored package var entityInspection: (request: SelectionRequest, revision: UInt64)?
    @ObservationIgnored package var blockInspection: (point: BlockPosition, revision: UInt64)?
    @ObservationIgnored package var pendingNBTDraft: NBTDraftSession.Draft?
    package var hasUnsavedChanges: Bool { statusModel.isDirty || objectModel.drafts.isDirty || isNewStructure }
    package private(set) var documentRevision: UInt64 = 0
    var selectionAnalysis: SelectionAnalysisSnapshot?
    package var currentAnalysis: SelectionAnalysisSnapshot? {
        guard !retired, let result = selectionAnalysis, result.request == selectionRequest, result.revision == documentRevision,
            result.materialsFingerprint == exportMaterials?.fingerprint
        else { return nil }
        return result
    }
    @ObservationIgnored package private(set) var documentBounds: BlockSelection?
    @ObservationIgnored package private(set) var currentView = DocumentView()
    @ObservationIgnored package var isolationBaseline: DocumentView?
    package var isolationTracksSelection = true
    package var isolationEntity: WorldEntity? {
        didSet {
            guard let isolation, isolationEntity != oldValue else { return }
            isolatedTerrain = nil
            isolationBaseline = nil
            isolationMask = IsolationMask(source: isolation, entity: isolationEntity)
            updateIsolationGeometry()
        }
    }
    package var isolation: BlockSelection? {
        didSet {
            if isolation != oldValue {
                isolatedTerrain = nil
                if isolation == nil { isolationEntity = nil }
                isolationBaseline = nil
                isolationMask = isolation.map { IsolationMask(source: $0, entity: isolationEntity) }
                isolationChanged?()
                updateIsolationGeometry()
            }
        }
    }
    package var isolationMask: IsolationMask?
    package var isolatedTerrain: IsolatedTerrain?
    package let isolationWork = LatestTask()
    @ObservationIgnored package var isolationChanged: (() -> Void)?
    package let showIsolation: @Sendable ([TerrainPacket]) async throws -> IsolatedTerrain?
    package var buildPlaneY: Int? { brushModel.planeY ?? isolation?.lower.y ?? documentBounds?.lower.y }
    package var brushBounds: BlockSelection? { brushModel.pointerTool == .erase || !brushModel.placeBlocks ? documentBounds ?? editingBounds : buildingBounds }
    package var buildingBounds: BlockSelection? {
        guard isolation != nil || documentBounds != nil else { return nil }
        return BlockSelection(
            BlockPosition(x: CoordinateLimits.horizontal.lowerBound, y: height.minimum, z: CoordinateLimits.horizontal.lowerBound),
            BlockPosition(x: CoordinateLimits.horizontal.upperBound, y: height.maximum - 1, z: CoordinateLimits.horizontal.upperBound))
    }
    package var editingBounds: BlockSelection? {
        guard let bounds = isolationMask?.extent ?? isolation ?? documentBounds else { return nil }
        return BlockSelection(
            BlockPosition(
                x: max(CoordinateLimits.horizontal.lowerBound, bounds.lower.x - 16), y: max(height.minimum, bounds.lower.y - 16),
                z: max(CoordinateLimits.horizontal.lowerBound, bounds.lower.z - 16)),
            BlockPosition(
                x: min(CoordinateLimits.horizontal.upperBound, bounds.upper.x + 16),
                y: min(height.maximum - 1, max(bounds.upper.y + 16, brushModel.planeY ?? bounds.upper.y)),
                z: min(CoordinateLimits.horizontal.upperBound, bounds.upper.z + 16)))
    }
    package var regionRequest: SelectionRequest? {
        if let region = selectionModel.region, let a = region.selected.a {
            return SelectionRequest(
                selection: BlockSelection(a, region.selected.b ?? a), shape: region.shape, cells: region.selected.cells, thickness: region.thickness)
        }
        return selectedEntity == nil ? selectionRequest : nil
    }
    package var placementName: String {
        guard let value = preview?.placement?.clipboard ?? placement.stamp?.clipboard else { return "Duplicate" }
        if value.isEntityOnly {
            let entities = value.entities ?? []
            guard entities.count == 1, let entity = entities.first, let id = entity["id"]?.text else { return "Entity group · \(entities.count)" }
            if id == "minecraft:item" { return entity["Item"]?["id"]?.text.map(ObjectNames.display) ?? "Dropped item" }
            return ObjectNames.display(id)
        }
        return "Structure · \(value.size.x) × \(value.size.y) × \(value.size.z)"
    }
    package let height: WorldHeight
    package let worldDataVersion: Int?
    package var usesTerrainBrush: Bool { brushModel.pointerTool == .paint && brushModel.brushOperation != .paint }
    package var brushAction: String {
        brushModel.pointerTool == .erase
            ? "erase" : usesTerrainBrush ? brushModel.brushOperation.rawValue.lowercased() : brushModel.placeBlocks ? "place" : "replace"
    }
    package var brushSettings: BrushSettings {
        usesTerrainBrush
            ? BrushSettings(radius: brushModel.brushRadius, shape: brushModel.terrainShape, axis: .y, height: 1)
            : BrushSettings(radius: brushModel.brushRadius, shape: brushModel.brushShape, axis: brushModel.brushAxis, height: brushModel.brushHeight)
    }
    @ObservationIgnored package var stroke: BrushStroke?
    @ObservationIgnored package var strokeStates: [BlockPosition: BlockState] = [:]
    @ObservationIgnored package var strokeSurface: SurfacePlacement.Surface?
    @ObservationIgnored package var strokeTool: PointerTool = .paint
    @ObservationIgnored package var strokeTerrain: TerrainBrushSettings?
    package var terrainStrokeOutline: BrushStrokeOutline?
    @ObservationIgnored package var strokeReleased = false
    @ObservationIgnored package let strokeInput = LatestTask()
    @ObservationIgnored package let strokePreviewWork = LatestTask()
    @ObservationIgnored package var strokeSamples = BrushStrokeSamples()
    @ObservationIgnored package var strokePreviewDirty = false
    @ObservationIgnored package var issues: (any IssueSink)? {
        didSet {
            operations.issues = issues
            search.issues = issues
        }
    }
    package private(set) var clipboard: BlockClipboard? {
        didSet { clipboardTicket &+= 1 }
    }
    package private(set) var copiedSelection: SelectionRequest?
    package private(set) var clipboardOrigin: BlockPosition?
    package var canRestoreCopiedSelection: Bool { copiedSelection != nil && !busy && preview == nil && !isStamping }
    package var selectedCells: Set<BlockPosition>? {
        get { selectionModel.selected.cells }
        set { selectionModel.selected.cells = newValue }
    }
    package var pasteOptions = PasteOptions()
    package var keepPlacing: Bool {
        get { pasteOptions.keepPlacing }
        set { pasteOptions.keepPlacing = newValue }
    }
    package var transformAxis: BlockAxis = .y
    package var mirrorAxis: BlockAxis = .x
    package var structure: StructureSource?
    package var isNewStructure = false
    @ObservationIgnored package var savedStructure: (@MainActor (StructureSource) -> Void)?
    @ObservationIgnored package var reviewDrafts: @MainActor () -> Void = {}
    package let allowedStates: [String: [String: Set<String>]]
    package let preferences: (any EditingPreferences)?
    @ObservationIgnored package let chooseFile: @MainActor (EditingFileRequest) async -> URL?
    @ObservationIgnored package let cancelFileChoice: @MainActor () -> Void
    @ObservationIgnored package let fileSelection = LatestTask()
    @ObservationIgnored package let chooseFirstSaveFile: @MainActor () async -> URL?
    package let files = WorkPool(name: "Editor files", count: 1)
    package let document: WorldDocument
    package let search: ObjectSearchSession
    package let projections: ProjectionSession
    @ObservationIgnored var roomProjections: ProjectionSession?
    package let changed: @Sendable (DocumentChange) async -> Void
    let operations: EditingOperations
    @ObservationIgnored package private(set) var clipboardTicket: UInt64 = 0
    private var operation: UUID? { operations.active?.id }
    package var preparing: Bool { operations.preparing }

    package init(
        document: WorldDocument,
        structure: StructureSource? = nil,
        allowedStates: [String: [String: Set<String>]] = [:],
        preferences: (any EditingPreferences)? = nil,
        height: WorldHeight = .overworld,
        worldDataVersion: Int? = nil,
        chooseFile: @escaping @MainActor (EditingFileRequest) async -> URL? = { _ in nil },
        cancelFileChoice: @escaping @MainActor () -> Void = {},
        chooseFirstSaveFile: @escaping @MainActor () async -> URL? = { nil },
        showPreview: @escaping @Sendable (PreviewGeometry?) async throws -> RenderPreview? = { _ in nil },
        showIsolation: @escaping @Sendable ([TerrainPacket]) async throws -> IsolatedTerrain? = { _ in nil },
        acceptPreview: @escaping @Sendable (RenderPreview, DocumentChange, Bool) async -> Void = { _, _, _ in },
        acceptBounds: @escaping @Sendable ([BlockSelection], DocumentChange, Bool) async -> Void = { _, _, _ in },
        changed: @escaping @Sendable (DocumentChange) async -> Void
    ) {
        self.document = document
        self.changed = changed
        self.structure = structure
        self.allowedStates = allowedStates
        self.showPreview = showPreview
        self.height = structure == nil ? height : WorldHeight(minimum: -2048, height: 4096)
        self.showIsolation = showIsolation
        self.acceptPreview = acceptPreview
        self.acceptBounds = acceptBounds
        self.worldDataVersion = worldDataVersion
        self.chooseFile = chooseFile
        self.cancelFileChoice = cancelFileChoice
        self.chooseFirstSaveFile = chooseFirstSaveFile
        self.preferences = preferences
        materialModel.recentMaterials = preferences?.recentMaterials ?? []
        let operations = EditingOperations(document: document)
        self.operations = operations
        let previewPool = WorkPool(name: "Selection preview", count: 1, priority: .interactive)
        self.previewPool = previewPool
        placement = PlacementSession(document: document, operations: operations, worker: previewPool)
        search = ObjectSearchSession(document: document)
        projections = ProjectionSession(
            document: document, settings: preferences?.preview ?? PreviewSettings(), persist: { [weak preferences] in preferences?.preview = $0 })
        placement.hintChanged = { [weak self] in if self?.preview == nil { self?.updatePreviewGeometry() } }
        placement.targetRefined = { [weak self] point in
            guard let self, self.presentedPreview?.awaitingSurface == true, let plan = self.preview?.placement,
                (plan.clipboard.isEntityOnly ? plan.position : plan.origin.vector) == point
            else { return }
            self.updatePreviewGeometry()
        }
        selectionModel.changed = { [weak self] in self?.selectionChanged() }
    }
    package var canCancel: Bool { !busy || operation != nil || historyTask != nil }
    package var selection: BlockSelection? { cornerA.map { BlockSelection($0, cornerB ?? $0) } }
    package var selectionRequest: SelectionRequest? { selectionModel.request }
    package var selectionCaptureUnavailable: String? {
        guard preview?.placement == nil, let request = selectionRequest, request.entity == nil else { return nil }
        do {
            try request.selection.validateEdit()
            return nil
        } catch { return error.localizedDescription + ". Reduce the A/B bounds." }
    }
    package var selectionSummary: String { selectedEntity.map { "Selected \(ObjectNames.label($0))" } ?? selection?.description ?? "No selection" }
    package var overlay: SelectionOverlay? {
        let proposal = presentedPreview?.proposal
        if isStamping || preview?.isPlacement == true, proposal == nil { return nil }
        guard brushModel.pointerTool == .select, proposal?.brush != true else { return nil }
        guard let selection = proposal?.extent ?? selection else { return nil }
        let box = sceneEntityBox
        let fallback = sceneEntity != nil && sceneEntityShape == nil && box != nil
        return SelectionOverlay(
            selection: selection, preview: proposal != nil, erase: proposal?.erase == true,
            brush: proposal?.brush == true, showsBounds: fallback || (proposal?.showsBlockBounds ?? (selectedEntity == nil)), box: box)
    }

    package func refreshStatus(searching addresses: Set<ColumnAddress> = []) async {
        let presentation = await document.presentation()
        guard let revision = acceptPresentation(presentation) else { return }
        if let selectedEntity, let identity = EntityIdentity(selectedEntity.data),
            let current = presentation.view.entities.values.joined().first(where: { EntityIdentity($0.data) == identity }),
            let point = try? EntityTree.block(current.data)
        {
            assignSelection(a: point, b: point, entity: current)
            return
        }
        await refreshSelectedEntity(revision: revision, searching: addresses)
    }

    private func acceptPresentation(_ presentation: DocumentPresentation) -> UInt64? {
        let state = presentation.status
        guard !operations.retired, state.revision >= documentRevision else { return nil }
        let revisionChanged = documentRevision != state.revision
        documentRevision = state.revision
        editHistory.reconcile(presentation.history)
        updateHistoryStatus()
        statusModel.isDirty = state.isDirty
        statusModel.savedFiles = presentation.savedFiles
        documentBounds = presentation.bounds
        currentView = presentation.view
        search.documentChanged(revision: state.revision)
        projections.documentChanged(presentation.view)
        refreshRoomProjections()
        if revisionChanged {
            closeHistoryInspection()
            statusModel.clearSavedMessage()
            updateRotationAxes()
            updateIsolationGeometry()
        }
        return state.revision
    }

    private func refreshSelectedEntity(revision: UInt64, searching addresses: Set<ColumnAddress>) async {
        guard let target = selectedEntity.map(SelectionEntity.init), let point = try? EntityTree.block(target.value.data) else { return }
        let version = selectionModel.targetVersion
        for address in [point.column] + addresses.subtracting([point.column]).sorted() {
            let column: ChunkColumn?
            do { column = try await document.column(address) } catch is CancellationError { return } catch {
                guard !Task.isCancelled, !operations.retired, documentRevision == revision,
                    selectionModel.targetVersion == version, selectedEntity == target.value
                else { return }
                fail(error, "Unable to refresh selected entity at chunk \(address.x), \(address.z)")
                return
            }
            guard !Task.isCancelled, !operations.retired, documentRevision == revision,
                selectionModel.targetVersion == version, selectedEntity == target.value
            else { return }
            if let current = column?.entities.first(where: { value in
                EntityIdentity(target.value.data).map { EntityIdentity(value.data) == $0 } ?? (value == target.value)
            }) {
                if current != target.value, let point = try? EntityTree.block(current.data) { assignSelection(a: point, b: point, entity: current) }
                return
            }
        }
        assignSelection(a: nil, b: nil)
    }

    private func selectionChanged() {
        closeHistoryInspection()
        virtualStructure = nil
        if isolation != nil, isolationTracksSelection {
            isolationEntity = selectedEntity
            isolation = selection
        }
        if preview == nil, placement.hint == nil {
            projections.update(selectionRequest, preservingModel: operations.active?.kind == .change || editHistory.running)
        }
        selectionModel.updateInformation(document: document, shapes: entityShapes)
        updateRotationAxes()
    }

    package func setPlacement(blocks: Bool? = nil, creatures: Bool? = nil) {
        guard placement.setContents(blocks: blocks, creatures: creatures) else { return }
        if var plan = preview?.placement {
            plan.blocks = placement.blocks
            plan.creatures = placement.creatures
            preview = .placement(plan)
        }
    }

    package func assignSelection(a: BlockPosition?, b: BlockPosition?, entity: WorldEntity? = nil) {
        selectionModel.selected = EditingSelectionState(a: a, b: b, entity: entity)
    }

    package func resetBlockInspection() {
        blockInspection = nil
        entityInspection = nil
        pendingNBTDraft = nil
        objectModel.inspectedState = ""
        objectModel.inspectedObject = false
        objectModel.drafts.deactivate()
    }

    package func proposeReplacement() {
        guard preview == nil, virtualStructure == nil else { return }
        propose(erase: false, replace: !materialModel.replaceAll, label: materialModel.replaceAll ? "Replace All → " + materialModel.blockIdentifier : nil)
        if brushModel.applyImmediately { apply() }
    }

    package func propose(erase: Bool, replace: Bool = false, label suppliedLabel: String? = nil) {
        guard selectedEntity == nil else {
            statusModel.message = "Select blocks to fill, replace or erase; open Objects to edit entity data"
            return
        }
        guard !busy, let selection else { return }
        do {
            try selection.validateEdit()
            selectionModel.picking.cancel()
            var edit = try materialModel.editInput.edit(in: selection, erase: erase, manual: erase)
            if !erase {
                materialModel.recentMaterials = Array(
                    ([edit.state.identifier] + materialModel.recentMaterials.filter { $0 != edit.state.identifier }).prefix(12))
                preferences?.recentMaterials = materialModel.recentMaterials
            }
            var label = suppliedLabel
            if replace {
                let match = try BlockCatalog.resolve(materialModel.replaceIdentifier)
                if materialModel.replaceMatch == .exactState { edit.matching = match } else { edit.predicate = .all([edit.predicate, .name(match.name)]) }
                if materialModel.replaceMatch == .material {
                    edit.materialReplacement = try BlockState(identifier: materialModel.editInput.identifier)
                }
                func name(_ state: BlockState) -> String {
                    let title = state.name.hasPrefix("minecraft:") ? ObjectNames.display(state.name) : state.name
                    let properties = state.properties.keys.sorted().map { $0 + "=" + state.properties[$0]! }.joined(separator: ",")
                    return title + (properties.isEmpty ? "" : " [" + properties + "]")
                }
                let source =
                    materialModel.replaceMatch == .exactState
                    ? try BlockState(identifier: materialModel.replaceIdentifier) : BlockState(name: match.name, properties: [:])
                let target = try BlockState(identifier: materialModel.editInput.identifier)
                let destination = edit.pattern.map { $0.entries.map { "\($0.weight) × " + name($0.state) }.joined(separator: "; ") } ?? name(target)
                label = "Replace \(name(source)) → \(destination) · \(materialModel.replaceMatch.rawValue)"
            }
            edit.shape = selectionModel.shape
            edit.cells = selectedCells
            edit.thickness = selectionModel.thickness
            let proposal = EditProposal.edit(edit, label: label)
            _ = try proposal.validatedEdits()
            placement.stopStamping()
            preview = proposal
            statusModel.message = "Apply to accept, Cancel to keep the world"
        } catch { fail(error) }
    }

    package func apply() {
        guard !busy, !brushModel.strokeActive else { return }
        if blockTransform.isUnchanged {
            preview = nil
            statusModel.message = "No changes · Original selection kept"
            return
        }
        guard canApplyPreview else { return }
        if placement.pendingCursor != nil, preview?.isPlacement == true {
            confirmPlacement(immediately: true)
            return
        }
        guard submitPreview(immediately: true) else { return }
        let retainedStamp = placement.stamp
        placement.stopStamping()
        placement.freezePlacement()
        if let retainedStamp { placement.stamp = retainedStamp }
    }

    @discardableResult package func submitPreview(immediately: Bool) -> Bool {
        guard let preview else { return false }
        if placement.pendingCursor != nil, preview.isPlacement {
            guard canApplyPreview, !busy, !placement.confirming else { return false }
            confirmPlacement(immediately: immediately)
            return true
        }
        if preview.isPlacement, presentedPreview?.awaitingSurface == true { return false }
        return submit(preview, immediately: immediately, preparation: previewGeneration)
    }

    @discardableResult package func submit(_ proposal: EditProposal, immediately: Bool) -> Bool {
        submit(proposal, immediately: immediately, preparation: nil)
    }

    package func submitStampHint(at point: SIMD3<Double>) -> Bool {
        guard preview == nil, let hint = placement.hint(at: point), presentedPreview?.generation == previewGeneration,
            presentedPreview?.edit != nil
        else { return false }
        return submit(hint, immediately: true, preparation: previewGeneration)
    }

    private func submit(_ proposal: EditProposal, immediately: Bool, preparation: UInt64?) -> Bool {
        guard !busy, !brushModel.strokeActive else { return false }
        do {
            let edits = try proposal.validatedEdits()
            if immediately {
                commit(proposal, edits: edits, preparation: preparation)
            } else {
                preview = proposal
                statusModel.message = "\(proposal.label) · Apply to accept, Cancel to keep the original"
            }
            return true
        } catch {
            fail(error)
            return false
        }
    }

    private func commit(_ proposal: EditProposal, edits: [RegionEdit], preparation generation: UInt64?) {
        let draft = pendingNBTDraft
        let bounds = edits.filter { $0.changesBlocks && $0.clipboard?.isEntityOnly != true }.map(\.selection)
        if preview == nil { pendingNBTDraft = nil }
        let work: @Sendable (WorldDocument, UUID) async throws -> DocumentChange = { [weak self] document, id in
            let prepared = await self?.preparedEdit(generation: generation)
            if let prepared, let change = try await document.apply(prepared, id: id) { return change }
            if await self?.hasPlacementBody(generation: generation) == true {
                let candidate = try await document.prepareEdit(edits, label: proposal.label).edit
                let prepared = await self?.preparedEdit(generation: generation) ?? candidate
                await self?.bindPlacementBody(prepared, generation: generation)
                if let change = try await document.apply(prepared, id: id) { return change }
            }
            return try await document.edit(edits, label: proposal.label, id: id)
        }
        switch proposal {
        case .quarantineRemoval:
            perform(label: proposal.label) { [weak self] document, id in
                guard let prepared = await self?.preparedEdit(generation: generation),
                    let change = try await document.apply(prepared, id: id)
                else {
                    throw WorldError.invalid("This record preview is no longer current. Cancel it and review the record in Issues again")
                }
                return change
            }
        case .growStructure(let selection):
            perform(label: proposal.label) { document, id in try await document.growStructure(to: selection, id: id) }
        case .createColumns(let selection):
            perform(label: proposal.label) { document, id in try await document.createColumns(selection, id: id) }
        case .entity(let plan):
            perform(label: proposal.label, selecting: plan.after, accepting: draft, work)
        case .placement(let plan):
            let retained = keepPlacing && proposal.placement?.source == nil && proposal.isPlacement ? proposal : nil
            let entity = proposal.displayedEntity
            perform(label: proposal.label, retaining: retained, selecting: entity, selectingBlocks: entity == nil ? plan.selection : nil, showing: bounds, work)
        case .stamps:
            perform(label: proposal.label, showing: bounds, work)
        case .edit(let edit, _, _):
            let entity = edit.clipboard?.isEntityOnly == true && !edit.removeEntities ? proposal.displayedEntity : nil
            perform(label: proposal.label, selecting: entity, accepting: draft, showing: bounds, erasing: proposal.erase, work)
        }
    }

    private func preparedEdit(generation: UInt64?) -> PreparedDocumentEdit? {
        guard let generation, generation == previewGeneration, presentedPreview?.generation == generation, presentedPreview?.awaitingSurface != true else {
            return nil
        }
        return presentedPreview?.edit
    }
    package var canApplyPreview: Bool {
        guard blockTransform.canApply else { return false }
        guard let preview, !placement.confirming, !placement.drawingStructureStroke else { return false }
        if let pendingNBTDraft {
            guard let current = objectModel.drafts.current(pendingNBTDraft.target), current.id == pendingNBTDraft.id,
                current.text == pendingNBTDraft.text, current.inputSnapshot == pendingNBTDraft.inputSnapshot,
                current.propertySnapshot == pendingNBTDraft.propertySnapshot
            else { return false }
        }
        if placement.pendingCursor != nil, preview.isPlacement { return true }
        if presentedPreview?.awaitingSurface == true { return false }
        guard previewFailure == nil else { return false }
        if case .quarantineRemoval = preview { return preparedEdit(generation: previewGeneration) != nil }
        return true
    }
    package var playerPreview = false { didSet { if playerPreview { closeHistoryInspection() } } }
    package var canNavigateHistory: Bool {
        !busy && preview == nil && !playerPreview && !brushModel.strokeActive && !placement.reading && !placement.drawingStructureStroke
    }

    package func undo() { if !blockTransform.navigate(-1, in: self) { navigateHistory(offset: -1) } }
    package func redo() { if !blockTransform.navigate(1, in: self) { navigateHistory(offset: 1) } }

    package func restoreHistory(to index: Int) {
        navigateHistory(target: index)
    }
    package func undoOnlyHistory(_ entry: HistoryEntry) { navigateHistory(only: entry) }

    package var historyClearRestriction: String? {
        if retired { return "This document is closed" }
        if busy { return "Wait for the current edit to finish" }
        if fileBusy { return "Wait for the current file operation to finish" }
        if preview != nil || playerPreview { return "Apply or cancel the preview first" }
        if brushModel.strokeActive { return "Finish the brush stroke first" }
        if placement.reading { return "Wait for the clipboard to finish loading" }
        if statusModel.history.entries.isEmpty { return "There is no history to clear" }
        return nil
    }
    package var canClearHistory: Bool { historyClearRestriction == nil }

    package func clearHistory(_ expected: DocumentHistory) {
        guard canClearHistory else { return }
        guard editHistory.presentation == expected else {
            statusModel.message = "History changed while confirmation was open. Review it before clearing."
            return
        }
        closeHistoryInspection()
        let id = UUID()
        let revision = documentRevision
        historyOperation = id
        statusModel.message = "Clearing history…"
        let issues = issues
        let activity = issues?.beginActivity(command: "Clear history", screen: structure == nil ? "World" : "Structure", revision: revision)
        historyTask = Task { [self] in
            defer {
                issues?.endActivity(activity)
                historyTask = nil
                historyOperation = nil
                updateHistoryStatus()
            }
            do {
                let history = try await document.clearHistory(revision: revision, id: id)
                editHistory.reset(to: history)
                await refreshStatus()
                statusModel.message = "History cleared · Current changes kept"
            } catch is CancellationError { statusModel.message = "History clearing cancelled" } catch { fail(error) }
        }
    }

    private func navigateHistory(target: Int? = nil, offset: Int = 0, only: HistoryEntry? = nil) {
        guard canNavigateHistory, historyTask == nil else { return }
        closeHistoryInspection()
        selectionModel.picking.cancel()
        placement.freezeStamping()
        placement.freezePlacement()
        blockTransform.cancel()
        let id = UUID()
        historyOperation = id
        let command = target == nil ? (offset < 0 ? "Undo" : "Redo") : "History"
        statusModel.message = command == "Undo" ? "Undoing…" : command == "Redo" ? "Redoing…" : "Updating history…"
        let issues = issues
        let activity = issues?.beginActivity(command: command, screen: structure == nil ? "World" : "Structure", revision: documentRevision)
        historyTask = Task { [self] in
            defer {
                issues?.endActivity(activity)
                historyTask = nil
                historyOperation = nil
                updateHistoryStatus()
            }
            do {
                try Task.checkCancellation()
                await refreshStatus()
                try Task.checkCancellation()
                if let only {
                    try await editHistory.undoOnly(only, document: document, id: id) { [self] change in
                        await refreshStatus(searching: change.affected)
                        await changed(change)
                    }
                    await refreshStatus()
                    statusModel.message = "Undo \(only.label) only · later independent actions kept"
                    return
                }
                let index = target ?? editHistory.cursor + offset
                let history = editHistory.presentation
                let range = min(index, history.cursor)..<max(index, history.cursor)
                let entries = history.entries.filter { range.contains($0.index - 1) }
                let direction = index < history.cursor ? "Undo" : "Redo"
                let label = entries.count == 1 ? direction + " " + entries[0].label : "\(direction) \(entries.count) actions"
                let count = HistoryEntry.countDescription(entries).map { " · " + $0 } ?? ""
                try await editHistory.travel(to: index, document: document, id: id) { [self] change in
                    await refreshStatus(searching: change.affected)
                    await changed(change)
                }
                await refreshStatus()
                statusModel.message = label + count
            } catch is CancellationError { statusModel.message = "History navigation cancelled" } catch { fail(error) }
        }
    }

    package func updateHistoryStatus() {
        statusModel.canUndo = editHistory.canUndo
        statusModel.canRedo = editHistory.canRedo
        statusModel.history = editHistory.presentation
    }

    package func cancel() {
        if closeHistoryInspection() { return }
        keepPlacing = false
        if fileSelection.running {
            fileSelection.cancel()
            cancelFileChoice()
            statusModel.fileMessage = "File selection cancelled"
            return
        }
        if let historyTask, let historyOperation {
            historyTask.cancel()
            Task { _ = await document.cancel(historyOperation) }
            statusModel.message = "Cancelling history navigation…"
            return
        }
        blockTransform.cancel()
        let wasStamping = isStamping
        placement.stopStamping()
        if brushModel.strokeActive || terrainStrokeOutline != nil {
            cancelStroke()
        } else if preparing {
            operations.cancelPreparation()
            statusModel.message = "Cancelling…"
        } else if operations.preparingFile {
            operations.cancelPreparation()
            statusModel.fileMessage = "Cancelling file operation…"
        } else if let operation {
            Task {
                let cancelled = await operations.cancel(operation)
                if self.operation == operation { statusModel.message = cancelled ? "Cancelling…" : "Accepting the change; Undo will reverse it" }
            }
        } else if fileBusy {
            statusModel.fileMessage = "Finishing the file operation…"
        } else if busy {
            statusModel.message = "Finishing the file operation…"
        } else {
            placement.freezePlacement()
            preview = nil
            selectionModel.picking.cancel()
            statusModel.message = wasStamping ? "Placement stopped" : "Preview cancelled"
        }
    }

    package func copy(_ intent: CopyIntent = .copy) {
        let move = intent == .move
        let place = intent == .duplicate || intent == .stamp
        let stamping = intent == .stamp
        if let virtualStructure {
            var options = pasteOptions
            options.keepPlacing = false
            retainClipboard(virtualStructure.value, origin: virtualStructure.origin)
            if stamping { pasteOptions = options }
            if place {
                paste(stamping: stamping, followCursor: true, label: "Duplicate")
            } else {
                statusModel.message = "Virtual structure copied · choose a destination, then Paste or Duplicate"
            }
            return
        }
        guard !busy, let selection, let request = selectionRequest else { return }
        if let reason = selectionCaptureUnavailable {
            statusModel.showActionError(reason)
            return
        }
        placement.stopStamping()
        placement.freezePlacement()
        let ticket = beginClipboardRead()
        let shape = selectionModel.shape
        let cells = selectedCells
        let thickness = selectionModel.thickness
        let files = files
        prepareAction("Copy") { document, id in
            let raw = request.entity == nil ? try await document.copy(selection, id: id) : try await document.readSelection(request).value
            return try await files.run {
                let value = request.entity == nil ? try raw.filtered(in: selection, shape: shape, cells: cells, thickness: thickness) : raw
                return (value, move ? value.sparsePositions(at: selection.lower) : nil)
            }
        } receive: { value, sourceCells in
            guard ticket == self.clipboardTicket else { return }
            self.clipboard = value
            self.copiedSelection = request
            self.clipboardOrigin = selection.lower
            self.clipboardAnchor = BlockPosition.zero
            if intent == .copy { self.pasteOptions = PasteOptions() }
            self.preview = nil
            self.placement.followsCursor = move || place
            if move {
                self.preview = .placement(
                    PlacementPlan(
                        clipboard: value, origin: selection.lower,
                        source: SelectionRequest(selection: selection, cells: sourceCells, entity: request.entity),
                        blocks: request.entity == nil && self.placement.blocks, creatures: self.placement.creatures))
            }
            if place {
                try self.preparePlacement(
                    stamping: stamping, followCursor: true, options: stamping ? self.pasteOptions : PasteOptions(), defaultContents: !stamping,
                    label: "Duplicate")
            }
            if !place {
                self.statusModel.message =
                    move
                    ? "Move the preview, click to fix its position, then Apply"
                    : request.entity == nil ? "Copied blocks, block entities and creatures" : "Copied the selected entity"
            }
        }
    }

    package func paste(stamping: Bool = false, followCursor: Bool = true, usingOptions: Bool = false, label: String? = nil) {
        guard !retired, !busy, clipboard != nil else { return }
        do {
            try preparePlacement(
                stamping: stamping, followCursor: followCursor, options: stamping || usingOptions ? pasteOptions : PasteOptions(),
                defaultContents: !stamping && !usingOptions, label: label)
        } catch { fail(error) }
    }

    func preparePlacement(
        stamping: Bool, followCursor: Bool, options: PasteOptions = PasteOptions(), origin: BlockPosition? = nil, defaultContents: Bool = true,
        label: String? = nil
    ) throws {
        guard let clipboard else { return }
        let point = cornerA ?? virtualStructure?.origin ?? BlockPosition.zero
        let origin = origin ?? point - clipboardAnchor
        let blocks = defaultContents ? !clipboard.isEntityOnly : placement.blocks
        let creatures = defaultContents || placement.creatures
        var applied = options
        if stamping {
            applied.copies = 1
            applied.step = .zero
            applied.keepPlacing = false
        }
        let plan = try applied.applying(to: PlacementPlan(clipboard: clipboard, origin: origin, blocks: blocks, creatures: creatures, label: label))
        if stamping {
            let stamp = StampPlacement(
                clipboard: clipboard, anchor: clipboardAnchor, predicate: plan.predicate, includeAir: options.includeAir, label: label ?? "Duplicate")
            _ = try stamp.edit(at: origin, blocks: blocks, creatures: creatures)
            placement.beginStamping(stamp)
            selectionModel.picking.cancel()
            preview = nil
            statusModel.message = structureStampHint
        } else {
            let proposal = EditProposal.placement(plan)
            placement.stopStamping()
            placement.freezePlacement()
            preview = proposal
            placement.followsCursor = followCursor
            blockTransform.cancel()
            statusModel.message =
                brushModel.applyImmediately
                ? "Move the preview, then click to place · Undo reverses the placement" : "Move the preview, click to fix its position, then Apply"
        }
        pasteOptions = options
        if stamping { keepPlacing = false }
        _ = placement.setContents(blocks: blocks, creatures: creatures)
    }

    @discardableResult package func movePreview(to point: BlockPosition) -> Bool {
        guard !busy, var plan = preview?.placement else { return false }
        do {
            plan.origin = point
            let moved = EditProposal.placement(plan)
            _ = try moved.validatedEdits()
            preview = .placement(blockTransform.relocate(plan))
            return true
        } catch {
            fail(error)
            return false
        }
    }

    package func transform(mirror: Bool, quarters: Int = 1) {
        if !isStamping, preview?.isPlacement == true || selection != nil {
            let fixedOrigin = preview?.placement.flatMap { $0.source == nil ? $0.origin : nil }
            if mirror { blockTransform.mirror(around: mirrorAxis, in: self) } else { blockTransform.turn(around: transformAxis, quarters: quarters, in: self) }
            if let fixedOrigin { blockTransform.move(fixedOrigin, in: self) }
            blockTransform.finish(in: self)
            return
        }
        guard !busy, let value = preview?.placement?.clipboard ?? placement.stamp?.clipboard ?? clipboard else { return }
        let original = preview?.placement ?? PlacementPlan(clipboard: value, origin: .zero)
        let cursor = placement.pendingCursor
        placement.freezeStamping()
        let transform = BlockTransform(axis: mirror ? mirrorAxis : transformAxis, mirror: mirror, allowLoss: !mirror)
        let allowed = allowedStates
        let files = files
        let originalAnchor = clipboardAnchor
        let followsCursor = placement.followsCursor
        let ticket = clipboardTicket
        placement.freezePlacement()
        let count = mirror ? 1 : (quarters % 4 + 4) % 4
        prepareAction(mirror ? "Mirror" : "Rotate") { _, _ in
            try await files.run {
                var result = original
                var anchor = originalAnchor
                for _ in 0..<count {
                    anchor = transform.point(anchor, size: result.clipboard.size)
                    result = try result.transformed(transform, allowed: allowed)
                }
                return (result, anchor)
            }
        } receive: { transformed, anchor in
            guard self.clipboardTicket == ticket else { return }
            let result = transformed.clipboard
            var proposal: EditProposal?
            if let current = self.preview?.placement {
                var plan = transformed
                let point = current.origin
                let position = current.position
                let origin = followsCursor ? point + originalAnchor - anchor : point
                plan.origin = origin
                if result.isEntityOnly { plan = try plan.movingEntity(to: position) }
                let current = EditProposal.placement(plan)
                _ = try current.validatedEdits()
                proposal = current
            }
            try self.placement.transformStamp(clipboard: result, anchor: anchor)
            self.blockTransform.cancel()
            self.clipboard = result
            if let virtual = self.virtualStructure {
                self.virtualStructure = VirtualStructure(value: result, name: virtual.name, origin: virtual.origin)
                self.projections.showVirtual(result)
            }
            self.clipboardAnchor = anchor
            if let proposal {
                self.preview = proposal
                self.placement.followsCursor = followsCursor
                if followsCursor, let cursor { self.trackPlacement(cursor.ray) }
            }
            self.statusModel.message =
                self.isStamping
                ? (self.brushModel.applyImmediately ? "Clipboard transformed · click to duplicate" : "Clipboard transformed · click to preview a copy")
                : "Clipboard transformed · Apply to accept the placement"
        }
    }

    package func selectConnected(planar: Bool) {
        guard !busy, let selection, let start = cornerA else { return }
        let plane = planar ? transformAxis : nil
        let files = files
        prepareAction("Select connected") { document, id in
            let value = try await document.copy(selection, id: id)
            return try await files.runCancellable { check in try value.connected(from: start, in: selection, plane: plane, check: check) }
        } receive: { cells in
            self.selectedCells = cells
            self.preview = nil
            self.statusModel.message = "Selected \(cells.count.formatted()) connected blocks inside the box"
        }
    }

    package func sampleBlock() {
        guard !busy, let p = cornerA else { return }
        prepareAction("Sample material") { document, id in
            try await Self.material(at: p, document: document, id: id)
        } receive: { state in
            self.adoptMaterial(state)
            self.statusModel.message = "Picked \(ObjectNames.display(state.name)) at A · \(p.x), \(p.y), \(p.z)"
        }
    }

    package func pickMaterial(_ ray: BlockRay) {
        prepareAction("Pick material") { document, id in
            guard let point = try await ray.pick(read: { try await document.column($0) }) else {
                throw WorldError.invalid("No block within 512 blocks; move closer")
            }
            return try await Self.material(at: point, document: document, id: id)
        } receive: { state in
            self.adoptMaterial(state)
        }
    }

    nonisolated private static func material(at p: BlockPosition, document: WorldDocument, id: UUID) async throws -> BlockState {
        let value = try await document.copy(BlockSelection(p, p), id: id)
        guard let state = value.state(BlockPosition.zero), !state.isOmitted else { throw WorldError.invalid("This cell is omitted from the structure") }
        return state
    }

    private func adoptMaterial(_ state: BlockState) {
        materialModel.blockIdentifier = state.identifier
        statusModel.message = "Material: \(state.identifier)"
    }

    package func nudge(_ axis: BlockAxis, amount: Int) {
        guard !busy else { return }
        let p = preview?.selection.lower ?? selection?.lower
        guard let p else { return }
        var delta = SIMD3<Int>.zero
        delta[axis.index] = amount
        let target = BlockPosition(x: p.x + delta.x, y: p.y + delta.y, z: p.z + delta.z)
        if preview?.isPlacement == true {
            movePreview(to: target)
            return
        }
        guard let selection else { return }
        let high = BlockPosition(x: selection.upper.x + delta.x, y: selection.upper.y + delta.y, z: selection.upper.z + delta.z)
        do {
            try BlockSelection(target, high).validateEdit()
            select(BlockSelection(target, high))
        } catch { fail(error) }
    }

    package func selectDocument() {
        guard !busy, let bounds = documentBounds else { return }
        select(bounds)
        statusModel.message = "Selected the whole structure"
    }

    package func retainClipboard(_ value: BlockClipboard?, origin: BlockPosition? = nil) {
        placement.stopStamping()
        clipboard = value
        clipboardAnchor = BlockPosition.zero
        copiedSelection = nil
        clipboardOrigin = value == nil ? nil : origin
        pasteOptions = PasteOptions()
    }

    package func beginClipboardRead() -> UInt64 {
        keepPlacing = false
        clipboardTicket &+= 1
        return clipboardTicket
    }

    package func restoreCopiedSelection() {
        guard canRestoreCopiedSelection, let request = copiedSelection else { return }
        placement.freezePlacement()
        selectionModel.picking.cancel()
        brushModel.pointerTool = .select
        selectionModel.shape = request.shape
        selectionModel.thickness = request.thickness
        selectionModel.selected = EditingSelectionState(a: request.selection.lower, b: request.selection.upper, entity: request.entity, cells: request.cells)
        statusModel.message = "Selection restored at the copied source · no blocks changed"
    }

    package func fail(_ error: Error, _ context: String? = nil) {
        let text = context.map { "\($0): \(error.localizedDescription)" } ?? error.localizedDescription
        statusModel.showActionError(text)
        issues?.report(text, code: error is WorldError ? "operation.rejected" : "operation.failed", operation: operations.diagnosticID)
    }

    package func fileAction(
        _ text: String, kind: EditingOperations.FileKind = .write, afterChange: Bool = false, updatesStatus: Bool = true,
        work: @escaping @MainActor () async throws -> Void
    ) {
        guard !fileBusy, !busy || afterChange && canQueueSave else { return }
        if updatesStatus { statusModel.fileMessage = text }
        let started = issues?.enabled == true ? ProcessInfo.processInfo.systemUptime : 0
        operations.startFile(
            kind: kind, afterChange: afterChange, diagnostics: issues?.enabled == true, command: text, screen: structure == nil ? "World" : "Structure",
            revision: documentRevision, work: work
        ) { [self] error in
            if let error {
                if error is CancellationError {
                    statusModel.fileMessage = "File operation cancelled"
                    issues?.action(text, status: "Cancelled", started: started, details: ["operation_id": operations.diagnosticID ?? ""])
                } else {
                    statusModel.fileMessage = error.localizedDescription
                    issues?.report(
                        "\(text.replacingOccurrences(of: "…",with: "")) failed: \(statusModel.fileMessage)", code: "file.failed",
                        operation: operations.diagnosticID)
                    issues?.action(
                        text, status: "Failed", started: started, details: ["operation_id": operations.diagnosticID ?? "", "error": statusModel.fileMessage])
                }
            } else {
                issues?.action(text, status: "Done", started: started, details: ["operation_id": operations.diagnosticID ?? ""])
            }
        }
    }

    package func perform(
        label: String? = nil, retaining retained: EditProposal? = nil, selecting entity: WorldEntity? = nil, selectingBlocks blocks: BlockSelection? = nil,
        accepting draft: NBTDraftSession.Draft? = nil, showing bounds: [BlockSelection] = [], erasing: Bool = false,
        _ work: @escaping @Sendable (WorldDocument, UUID) async throws -> DocumentChange
    ) {
        guard !busy else { return }
        let clipboardGeneration = clipboardTicket
        selectionModel.picking.cancel()
        statusModel.message = "Reading the required blocks…"
        let label = label ?? preview?.label ?? "Edit"
        let started = issues?.enabled == true ? ProcessInfo.processInfo.systemUptime : 0
        let region =
            issues?.enabled == true ? selection.map { "\($0.lower.x),\($0.lower.y),\($0.lower.z):\($0.upper.x),\($0.upper.y),\($0.upper.z)" } ?? "" : ""
        let previewWork = previewWork
        let needsPreview = preview != nil && presentedPreview?.isPlacementBody != true
        let selectionBefore = selectionModel.snapshot
        if !needsPreview { previewWork.cancel() }
        operations.start(
            kind: .change, command: label, screen: structure == nil ? "World" : "Structure", revision: documentRevision,
            work: { document, id in
                if needsPreview { try await previewWork.waitCancellable() }
                try Task.checkCancellation()
                return try await work(document, id)
            }
        ) { [self] result in
            switch result {
            case .success(let change):
                if let command = change.commandID, let presentation = presentedPreview,
                    presentation.edit?.identifier == command, let render = presentation.render
                {
                    await acceptPreview(render, change, erasing)
                } else if !bounds.isEmpty {
                    await acceptBounds(bounds, change, erasing)
                }
                if let draft {
                    objectModel.drafts.accept(draft)
                    statusModel.clearDataError()
                }
                let shape = presentedPreview?.shape
                if let entity, let point = try? EntityTree.block(entity.data) {
                    let identity = change.placedEntityID ?? EntityIdentity(entity.data)
                    let current = identity.flatMap { identity in change.view.entities[point.column]?.first { EntityIdentity($0.data) == identity } } ?? entity
                    assignSelection(a: point, b: point, entity: current)
                    selectionModel.selectedShape = shape
                } else if let blocks {
                    assignSelection(a: blocks.lower, b: blocks.upper)
                }
                await refreshStatus(searching: change.affected)
                let entry = statusModel.history.entries.first { $0.index == statusModel.history.cursor && $0.label == change.label }
                statusModel.message = entry?.summary ?? change.label
                await changed(change)
                let followup = keepPlacing && clipboardTicket == clipboardGeneration ? retained : nil
                preview = followup
                if change.changedBlocks > 0 {
                    editHistory.recordSelection(before: selectionBefore, after: selectionModel.snapshot) { [weak self] snapshot in
                        self?.selectionModel.restore(snapshot)
                    }
                }
                if followup != nil { placement.followsCursor = true }
                if let selection, selectedEntity == nil, change.affected.contains(selection.lower.column) {
                    selectionModel.updateInformation(document: document, shapes: entityShapes)
                }
                issues?.action(
                    change.label, status: "Done", started: started,
                    details: [
                        "operation_id": operations.diagnosticID ?? "", "blocks": String(change.changedBlocks), "revision": String(change.revision),
                        "selection": region,
                    ])
            case .failure(let error):
                if error is CancellationError {
                    statusModel.message = "Cancelled; no blocks changed"
                    issues?.action(label, status: "Cancelled", started: started, details: ["operation_id": operations.diagnosticID ?? ""])
                } else {
                    fail(error)
                    issues?.action(
                        label, status: "Failed", started: started,
                        details: ["operation_id": operations.diagnosticID ?? "", "error": error.localizedDescription, "selection": region])
                }
                await refreshStatus()
            }
        }
    }

    package func finish(drainRendering: Bool = true) async {
        retire()
        isolatedTerrain = nil
        await settleAcceptedChanges()
        if drainRendering { await settleCurrentAction() }
        if previewCleanup == nil {
            let showPreview = showPreview
            previewCleanup = Task { _ = try? await showPreview(nil) }
        }
        if drainRendering { await previewCleanup?.value }
    }

    package func waitForAction() async {
        await blockTransform.waitUntilIdle()
        await operations.waitForAction()
        await historyTask?.value
    }

    package func pauseBackgroundWork() {
        terrainStrokeOutline = nil
        isolationWork.cancel()
        brushHoverWork.cancel()
        blockTransform.freeze()
        placement.freezePlacement()
        placement.freezeStamping()
        selectionModel.information.cancel()
        selectionModel.picking.cancel()
        search.cancel()
        projections.cancel()
        roomProjections?.cancel()
        previewWork.cancel()
        placementBodyWork.cancel()
        if placementBody?.prepared != true { placementBody = nil }
        rotationWork.cancel()
        operations.cancelPreparation()
    }

    package func cancelBackgroundWork() {
        blockTransform.cancel()
        placement.stop()
        cancelStroke()
        pauseBackgroundWork()
        clearPlacementBody()
    }

    package func settleAcceptedChanges() async {
        await historyTask?.value
        await operations.settleAcceptedChanges()
    }

    package func settleCurrentAction() async {
        await historyTask?.value
        await operations.settle()
    }

    package func retire() {
        closeHistoryInspection()
        guard !retired else { return }
        operations.retire()
        objectModel.drafts.cancelInput()
        historyTask?.cancel()
        fileSelection.cancel()
        cancelFileChoice()
        cancelBackgroundWork()
        roomProjections?.update(nil)
        roomProjections = nil
    }

    package func acceptProposal(_ proposal: EditProposal) {
        if submit(proposal, immediately: false) { placement.stopStamping() }
    }

    package func prepareProposal(_ label: String, work: @escaping @Sendable (BlockClipboard, @Sendable () throws -> Void) throws -> EditProposal) {
        prepareClipboard(label, work: work, receive: acceptProposal)
    }

    package func prepareClipboard<Value: Sendable>(
        _ label: String, region: BlockSelection? = nil, work: @escaping @Sendable (BlockClipboard, @Sendable () throws -> Void) throws -> Value,
        receive: @escaping @MainActor (Value) throws -> Void
    ) {
        guard !busy, let area = region ?? selection else { return }
        let files = files
        prepareAction(
            label,
            work: { document, id in
                let value = try await document.copy(area, id: id)
                return try await files.runCancellable { check in try work(value, check) }
            }, receive: receive)
    }

    package func prepareAction<Value: Sendable>(
        _ label: String, updatesStatus: Bool = true, work: @escaping @Sendable (WorldDocument, UUID) async throws -> Value,
        receive: @escaping @MainActor (Value) throws -> Void
    ) {
        guard !busy else { return }
        selectionModel.picking.cancel()
        if updatesStatus { statusModel.message = "\(label)…" }
        operations.start(kind: .preparation, command: label, screen: structure == nil ? "World" : "Structure", revision: documentRevision, work: work) {
            [self] result in
            do { try receive(result.get()) } catch is CancellationError { statusModel.message = "\(label) cancelled" } catch { fail(error, label) }
        }
    }
}
