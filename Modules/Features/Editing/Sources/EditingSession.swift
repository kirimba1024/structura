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
import Streaming
import Voxel
import WorldFiles
import WorldModel

package enum CopyIntent { case copy, move }

@Observable @MainActor package final class EditingSession {
    package let selectionModel = EditingSelectionModel()
    package let brushModel: EditingBrushModel
    let gestureQueue = EditingGestureQueue()
    package let groundModel = EditingGroundModel()
    package let shapeModel = EditingShapeModel()
    package let layerModel = EditingLayerModel()
    package let spaceModel = EditingSpaceModel()
    package var trimCopyMargins = false
    package let generationModel = EditingGenerationModel()
    package let materialModel = EditingMaterialModel()
    package let objectModel = EditingObjectModel()
    package let statusModel = EditingStatusModel()
    package let editHistory = EditingHistory()
    @ObservationIgnored package weak var historyReadiness: (any EditorHistoryReadiness)?
    package private(set) var previewHistoryID = UUID()
    package private(set) var previewHistoryLabel: String?
    @ObservationIgnored package var cursorPreview = false
    package let groupMoveWork = LatestTask()
    package var preparingGroupMove = false
    package var groupMovePosition: BlockPosition?
    @ObservationIgnored package var groupMoveFinish: Task<Void, Never>?
    package let historyInspectionWork = LatestTask()
    package var inspectedHistoryEntry: HistoryEntry?
    package var historyInspection: HistoryInspectionPresentation?
    package var historyInspectionDetail = ""
    @ObservationIgnored private var previewCleanup: Task<Void, Never>?
    package var cornerA: BlockPosition? { selectionModel.selected.a }
    package var cornerB: BlockPosition? { selectionModel.selected.b }
    package var selectedEntity: WorldEntity? { selectionModel.selected.entity }
    private var previewProposal: EditProposal?
    private var replacementContext: ReplacementContext?
    private var replacementFeedback: ReplacementFeedback?
    package var preview: EditProposal? { previewProposal }
    package var virtualStructure: VirtualStructure?
    package var entityShapes: EntityShapeCache?
    package let blockTransform = BlockTransformSession()
    package let placement: PlacementSession
    package var isStamping: Bool { brushModel.pointerTool == .paint && placement.isStamping && preview?.isPlacement != true }
    package var paintClipboard: BlockClipboard? { placement.stamp?.clipboard }
    package var placementAnchor: BlockPosition {
        if let plan = preview?.placement { return placement.anchor ?? (plan.source == nil ? clipboardAnchor : .zero) }
        if isStamping { return placement.stamp?.anchor ?? placement.anchor ?? clipboardAnchor }
        return .zero
    }
    package private(set) var previewDetail = ""
    package private(set) var previewFailure: String?
    package private(set) var presentedPreview: PreviewPresentation?
    var placementReviewGeneration: UInt64?
    var entityMotion: EntityMotion?
    package func replacePreview(_ proposal: EditProposal?, accepting draft: NBTEditInput.Snapshot?, keepingEntityMotion: Bool = false) {
        replacementContext = nil
        if proposal?.isPlacement != true, placement.awaitingTarget {
            placement.awaitingTarget = false
            placement.freezePlacement()
        }
        if !keepingEntityMotion { entityMotion = nil }
        if !cursorPreview, proposal != nil || previewProposal != nil {
            previewHistoryID = UUID()
            previewHistoryLabel = proposal?.label
        }
        previewProposal = proposal
        previewDataInput = proposal == nil ? nil : draft
        if proposal == nil {
            if !blockTransform.publishing { blockTransform.cancel() }
            if !brushModel.strokeActive, !preparing { strokeOutline = nil }
        }
        updatePreviewGeometry()
    }
    func beginPreviewPreparation() -> UInt64 {
        previewGeneration &+= 1
        previewFailure = nil
        describePreview("Preparing exact preview…")
        return previewGeneration
    }
    func describePreview(_ detail: String) { previewDetail = detail }
    func presentPreview(_ presentation: PreviewPresentation?, detail: String? = nil, failure: String? = nil) {
        if let detail {
            describePreview(detail)
            previewFailure = failure
        } else if presentation == nil {
            describePreview("")
            previewFailure = nil
        }
        presentedPreview = presentation
        if entityMotion != nil, presentation?.proposal.displayedEntity != entityMotion?.base { entityMotion = nil }
        if presentation?.render != nil { placement.clearStrokePreview() }
        clearResolvedStrokeOutline()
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
        if let entityMotion { return entityMotion.plan.after }
        if let presentedPreview { return presentedPreview.proposal.displayedEntity }
        return isStamping || preview?.isPlacement == true ? nil : selectedEntity
    }
    package var sceneEntityShape: EntityShape? {
        if let entityMotion { return entityMotion.shape }
        if let presentedPreview { return presentedPreview.shape }
        guard !isStamping, preview?.isPlacement != true else { return nil }
        return selectionModel.selectedShape
    }
    package var sceneEntityBox: OutlineBox? {
        if presentedPreview == nil, selectionModel.preparingEntityShape { return nil }
        if let shape = sceneEntityShape { return OutlineBox(lower: shape.lower, upper: shape.upper) }
        return sceneEntity.flatMap(EntityBounds.box).map { OutlineBox(lower: $0.lower, upper: $0.upper) }
    }
    package let previewWork = LatestTask()
    package var entityPreviewReuse = EntityPreview.Reuse()
    @ObservationIgnored package let placementBodyWork = LatestTask()
    @ObservationIgnored package var placementBody: PlacementBodyState?
    @ObservationIgnored package private(set) var previewGeneration: UInt64 = 0
    package let rotationWork = LatestTask()
    package var rotationAxes: Set<BlockAxis> = []
    @ObservationIgnored package var rotationTarget: SelectionRequest?
    @ObservationIgnored package var rotationRevision: UInt64?
    package var previewTicket: UInt64 { previewWork.generation }
    package let previewPool: WorkPool
    package let showPreview: @Sendable (PreviewGeometry?) async throws -> PreparedPreview?
    package let acceptPreview: @Sendable (PreparedPreview, DocumentChange, Bool) async -> Void
    package let acceptBounds: @Sendable ([BlockSelection], DocumentChange, Bool) async -> Void
    package var busy: Bool { operations.busy }
    package var currentChange: EditingOperations.ChangeResult? { operations.currentChange }
    package var navigatingHistory: Bool { operations.active?.kind == .history }
    package var fileBusy: Bool { operations.fileBusy }
    package var preparingFile: Bool { operations.preparingFile }
    package var hasAcceptedWrites: Bool { operations.hasAcceptedWrites }
    package func waitForAcceptedWrites() async { await operations.waitForAcceptedWrites() }
    package var retired: Bool { operations.retired }
    package func chooseMaterial(_ name: String) {
        cancelActiveStroke()
        placement.stop()
        clipboardTicket &+= 1
        if preview != nil { replacePreview(nil, accepting: nil) }
        materialModel.blockIdentifier = name
        hoverBrush(at: nil)
    }
    package func chooseReplacementMaterial(_ name: String) {
        materialModel.replacement.blockIdentifier = name
    }
    package let brushHoverWork = LatestTask()
    @ObservationIgnored package var brushHoverPoint: BlockPosition?
    @ObservationIgnored package var brushHoverSurface: SurfacePlacement.Surface?
    package var brushHoverKey: BrushHoverKey?
    var terrainHover: TerrainHover?
    package let terrainCachedColumns: @Sendable ([ColumnAddress]) async -> [ColumnAddress: ChunkColumn]
    package let terrainScope: ObjectAnchors.Scope
    package var exportMaterials: MaterialLibrary? {
        didSet {
            projections.materials = exportMaterials
            roomProjections?.materials = exportMaterials
            if exportMaterials?.identity != oldValue?.identity {
                isolationGeometry = nil
                if isolation != nil {
                    isolationPresentation = nil
                    updateIsolationGeometry()
                }
            }
        }
    }
    package func updateResources(_ materials: MaterialLibrary) {
        guard !retired else { return }
        let history = inspectedHistoryEntry
        closeHistoryInspection()
        previewWork.cancel()
        clearPlacementBody()
        entityPreviewReuse = EntityPreview.Reuse()
        allowedStates = materials.models?.propertyValues ?? [:]
        presentPreview(nil)
        exportMaterials = materials
        reloadSelectionInformation()
        updatePreviewGeometry()
        if let history { inspectHistory(history) }
    }
    package var clipboardAnchor = BlockPosition.zero
    @ObservationIgnored package var entityInspection: (request: SelectionRequest, revision: UInt64)?
    @ObservationIgnored package var blockInspection: (point: BlockPosition, revision: UInt64)?
    @ObservationIgnored package private(set) var previewDataInput: NBTEditInput.Snapshot?
    package var hasUnsavedChanges: Bool { statusModel.isDirty }
    package private(set) var documentRevision: UInt64 = 0
    var selectionComposition: SelectionCompositionSnapshot?
    package var currentSelectionComposition: SelectionCompositionSnapshot? {
        guard !retired, let result = selectionComposition else { return nil }
        if let virtualStructure { return result.virtualID == virtualStructure.id ? result : nil }
        return result.virtualID == nil && result.request == selectionRequest && result.revision == documentRevision ? result : nil
    }
    var selectionAnalysis: SelectionAnalysisSnapshot?
    package var currentAnalysis: SelectionAnalysisSnapshot? {
        guard !retired, let result = selectionAnalysis, result.materialsFingerprint == exportMaterials?.fingerprint else { return nil }
        if let virtualStructure { return result.virtualID == virtualStructure.id ? result : nil }
        guard result.virtualID == nil, result.request == selectionRequest, result.revision == documentRevision else { return nil }
        return result
    }
    var analysisAttempt: SelectionAnalysisInput?
    var analysisInProgress = false
    var analysisFailure: String?
    package var currentAnalysisFailure: String? { analysisAttempt == analysisInput ? analysisFailure : nil }
    package var analyzingSelection: Bool { analysisAttempt == analysisInput && analysisInProgress }
    package private(set) var documentBounds: BlockSelection?
    package let structureBoundsEditor = StructureBoundsEditor()
    @ObservationIgnored package private(set) var currentView = DocumentView()
    @ObservationIgnored package var isolationBaseline: DocumentView?
    @ObservationIgnored package var isolationGeometry: IsolationMesher.Result?
    package var isolationTracksSelection = true
    package var isolationEntity: WorldEntity? {
        didSet {
            guard let isolation, isolationEntity != oldValue else { return }
            isolationPresentation = nil
            acceptedIsolationStroke = nil
            isolationBaseline = nil
            isolationGeometry = nil
            isolationMask = IsolationMask(source: isolation, entity: isolationEntity)
            updateIsolationGeometry()
        }
    }
    package var isolation: BlockSelection? {
        didSet {
            if isolation != oldValue {
                if isolationTracksSelection || oldValue == nil || isolation == nil {
                    isolationPresentation = nil
                    acceptedIsolationStroke = nil
                }
                if isolation == nil { isolationEntity = nil }
                isolationBaseline = nil
                isolationGeometry = nil
                isolationMask = isolation.map { IsolationMask(source: $0, entity: isolationEntity) }
                isolationChanged?()
                updateIsolationGeometry()
            }
        }
    }
    package var isolationMask: IsolationMask?
    package var isolationPresentation: (terrain: PreparedIsolation, revision: UInt64)?
    package var isolatedTerrain: PreparedIsolation? { isolationPresentation?.terrain }
    var acceptedIsolationStroke: (feedback: BrushStrokeFeedback?, revision: UInt64)?
    package var isolatedStrokeFeedback: BrushStrokeFeedback? { acceptedIsolationStroke?.feedback }
    package let isolationWork = LatestTask()
    @ObservationIgnored package var isolationChanged: (() -> Void)?
    package let showIsolation: @Sendable ([TerrainPacket]) async throws -> PreparedIsolation?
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
        guard let value = preview?.placement?.clipboard ?? placement.stamp?.clipboard else { return "Paste" }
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
    package var usesTerrainBrush: Bool { brushModel.pointerTool == .terrain }
    package var brushSettings: BrushSettings {
        usesTerrainBrush
            ? BrushSettings(width: brushModel.brushWidth, shape: brushModel.terrainShape, axis: .y, height: 1)
            : BrushSettings(width: brushModel.brushWidth, shape: brushModel.brushShape, axis: brushModel.brushAxis, height: brushModel.brushHeight)
    }
    @ObservationIgnored var strokeState = EditingStrokeState()
    package var strokeOutline: BrushStrokeOutline?
    @ObservationIgnored package let strokeInput = LatestTask()
    @ObservationIgnored package let strokePreviewWork = LatestTask()
    @ObservationIgnored package var strokeSamples = BrushStrokeSamples()
    @ObservationIgnored package var issues: (any IssueSink)? {
        didSet {
            operations.issues = issues
            search.issues = issues
            selectionModel.issues = issues
        }
    }
    @ObservationIgnored package var clipboardWillCopy: (@MainActor () -> Void)?
    @ObservationIgnored package var clipboardCopied: (@MainActor (BlockClipboard, (name: String, tags: [String])?) -> Void)?
    package private(set) var clipboard: BlockClipboard? {
        didSet {
            clipboardTicket &+= 1
            preparedClipboardPaste = nil
        }
    }
    package private(set) var copiedSelection: SelectionRequest?
    package private(set) var clipboardOrigin: BlockPosition?
    package var canRestoreCopiedSelection: Bool { copiedSelection != nil && !busy && preview == nil }
    package var selectedCells: Set<BlockPosition>? {
        get { selectionModel.selected.cells }
        set { selectionModel.selected.cells = newValue }
    }
    package var pasteOptions = PasteOptions()
    var preparedClipboardPaste: PreparedClipboardPaste?
    package var transformAxis: BlockAxis = .y
    package var mirrorAxis: BlockAxis = .x
    package var structure: StructureSource?
    package var isNewStructure = false
    @ObservationIgnored package var savedStructure: (@MainActor (StructureSource) -> Void)?
    package private(set) var allowedStates: [String: [String: Set<String>]]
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
        terrainCachedColumns: @escaping @Sendable ([ColumnAddress]) async -> [ColumnAddress: ChunkColumn] = { _ in [:] },
        terrainScope: ObjectAnchors.Scope = .structure,
        chooseFile: @escaping @MainActor (EditingFileRequest) async -> URL? = { _ in nil },
        cancelFileChoice: @escaping @MainActor () -> Void = {},
        chooseFirstSaveFile: @escaping @MainActor () async -> URL? = { nil },
        showPreview: @escaping @Sendable (PreviewGeometry?) async throws -> PreparedPreview? = { _ in nil },
        showIsolation: @escaping @Sendable ([TerrainPacket]) async throws -> PreparedIsolation? = { _ in nil },
        acceptPreview: @escaping @Sendable (PreparedPreview, DocumentChange, Bool) async -> Void = { _, _, _ in },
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
        self.terrainCachedColumns = terrainCachedColumns
        self.terrainScope = terrainScope
        self.chooseFile = chooseFile
        self.cancelFileChoice = cancelFileChoice
        self.chooseFirstSaveFile = chooseFirstSaveFile
        self.preferences = preferences
        brushModel = EditingBrushModel(applyMode: preferences?.applyMode ?? EditingApplyMode())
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
            guard let self, self.presentedPreview?.awaitingSurface == true, self.presentedPreview?.generation == self.previewGeneration,
                let plan = self.preview?.placement,
                (plan.isEntityOnly ? plan.position : plan.origin.vector) == point
            else { return }
            self.updatePreviewGeometry()
        }
        selectionModel.changed = { [weak self] in self?.selectionChanged() }
    }
    package var canCancel: Bool { gestureQueue.pending || !busy || operation != nil }
    package var selection: BlockSelection? { cornerA.map { BlockSelection($0, cornerB ?? $0) } }
    package var selectionRequest: SelectionRequest? { selectionModel.request }
    package var structureTaskUnavailable: String? {
        if busy || fileBusy { return "Wait for the current operation to finish" }
        if preview != nil { return "Apply or cancel the current preview first" }
        if selectedEntity != nil || selectedGroup != nil || selection == nil && virtualStructure == nil {
            return "Select blocks or a region in this structure first"
        }
        return nil
    }

    package var copyUnavailable: String? {
        if retired { return "This document is closed" }
        if busy || fileBusy { return "Wait for the current operation to finish" }
        if preview != nil { return "Apply or cancel the current preview first" }
        if virtualStructure != nil { return nil }
        if selectionRequest == nil { return "Select blocks or a region first" }
        return selectionCaptureUnavailable
    }

    package var selectionCaptureUnavailable: String? {
        guard preview?.placement == nil, let request = selectionRequest, request.entity == nil else { return nil }
        do {
            try request.selection.validateEdit()
            return nil
        } catch { return error.localizedDescription + ". Reduce the A/B bounds." }
    }
    package var selectionSummary: String {
        selectedGroup.map { "Selected \($0.entities.count) entities" } ?? selectedEntity.map { "Selected \(ObjectNames.label($0))" } ?? selection?.description
            ?? "No selection"
    }
    package var overlay: SelectionOverlay? {
        let proposal = presentedPreview?.proposal
        if isStamping || preview?.isPlacement == true, proposal == nil { return nil }
        guard brushModel.pointerTool == .select, proposal?.brush != true else { return nil }
        guard let selection = proposal?.extent ?? displayedGroup?.bounds ?? selection else { return nil }
        if let group = displayedGroup {
            let boxes = group.entities.compactMap(EntityBounds.box)
            let box = boxes.reduce(nil as OutlineBox?) { result, value in
                result.map {
                    OutlineBox(
                        lower: SIMD3(min($0.lower.x, value.lower.x), min($0.lower.y, value.lower.y), min($0.lower.z, value.lower.z)),
                        upper: SIMD3(max($0.upper.x, value.upper.x), max($0.upper.y, value.upper.y), max($0.upper.z, value.upper.z)))
                } ?? OutlineBox(lower: value.lower, upper: value.upper)
            }
            return SelectionOverlay(selection: selection, preview: proposal != nil, erase: false, brush: false, showsBounds: true, box: box)
        }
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
        let resizeIsolation = !isolationTracksSelection && isolation != nil && isolation != presentation.bounds && documentBounds != presentation.bounds
        if documentBounds != presentation.bounds {
            documentBounds = presentation.bounds
            if resizeIsolation { isolation = presentation.bounds }
        }
        if structureBoundsEditor.snapshot?.revision != state.revision { structureBoundsEditor.cancel() }
        currentView = presentation.view
        search.documentChanged(revision: state.revision)
        projections.documentChanged(presentation.view)
        refreshRoomProjections()
        if revisionChanged {
            closeHistoryInspection()
            statusModel.clearSavedMessage()
            updateRotationAxes()
            if !resizeIsolation { updateIsolationGeometry() }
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
        cancelGroupMovement()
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

    package func reloadSelectionInformation() {
        guard !retired else { return }
        selectionModel.updateInformation(document: document, shapes: entityShapes)
    }

    package func setPlacement(blocks: Bool? = nil, creatures: Bool? = nil) {
        let blocks = blocks ?? placement.blocks
        let creatures = creatures ?? placement.creatures
        guard blocks || creatures else { return }
        var plan = preview?.placement
        plan?.blocks = blocks
        plan?.creatures = creatures
        if plan?.needsContents ?? (placement.stamp?.content.needsContents(blocks: blocks, creatures: creatures) == true) {
            if blockTransform.prepareContents(blocks: blocks, creatures: creatures, in: self) { return }
            var input = pasteOptionsInput(for: .placement)
            input.blocks = blocks
            input.creatures = creatures
            do { try preparePasteOptions(input, target: pasteOptionsTarget(for: .placement)) } catch { fail(error) }
            return
        }
        guard placement.setContents(blocks: blocks, creatures: creatures) else { return }
        if let plan {
            blockTransform.setContents(blocks: blocks, creatures: creatures)
            replacePreview(.placement(plan), accepting: previewDataInput)
        }
    }

    package func assignSelection(a: BlockPosition?, b: BlockPosition?, entity: WorldEntity? = nil) {
        selectionModel.selected = EditingSelectionState(a: a, b: b, entity: entity)
    }

    package func resetBlockInspection() {
        objectModel.clearBatchNBTInput()
        blockInspection = nil
        entityInspection = nil
        previewDataInput = nil
        objectModel.inspectedState = ""
        objectModel.inspectedObject = false
        objectModel.dataInput.deactivate()
    }

    package func proposeReplacement() {
        guard !retired, !busy, !fileBusy, !brushModel.strokeActive, selectedEntity == nil, virtualStructure == nil, let target = selectionRequest,
            preview == nil || isReplacementPreview
        else { return }
        let input = replacementInput
        let revision = documentRevision
        replacementFeedback =
            brushModel.applyImmediately ? ReplacementFeedback(input: input, target: target, revision: revision, state: .preparing) : nil
        let submitted = propose(
            erase: false, replace: !materialModel.replaceAll,
            label: materialModel.replaceAll ? "Replace All → " + materialModel.replacement.blockIdentifier : nil,
            material: materialModel.replacement.editInput, clearInside: input.clearInside, preservingMaterialProperties: input.match == .material)
        if !submitted, preview != nil { replacePreview(nil, accepting: nil) }
        replacementContext = ReplacementContext(
            input: input, target: target, revision: revision, preview: preview == nil ? nil : previewHistoryID, updatesPreview: !brushModel.applyImmediately)
        if !busy, let error = statusModel.actionError { replacementFeedback?.state = .failure(error) }
    }

    package var canClearReplacementInside: Bool { selectionModel.shape == .shell && materialModel.replaceMatch != .material }

    package var replacementInput: ReplacementInput {
        ReplacementInput(
            material: materialModel.replacement.editInput, source: materialModel.replaceIdentifier, all: materialModel.replaceAll,
            match: materialModel.replaceMatch, clearInside: canClearReplacementInside ? materialModel.replacement.clearInside : nil)
    }

    package var isReplacementPreview: Bool { preview != nil && replacementContext?.preview == previewHistoryID }

    package var replacementFailure: String? {
        guard let context = replacementContext, context.updatesPreview, context.input == replacementInput,
            context.target == selectionRequest, context.revision == documentRevision
        else { return nil }
        return statusModel.actionError
    }

    package var replacementResult: ReplacementFeedback? {
        guard !retired, brushModel.applyImmediately, let result = replacementFeedback,
            result.input == replacementInput, result.target == selectionRequest,
            result.state == .preparing || result.revision == documentRevision
        else { return nil }
        return result
    }

    package func refreshReplacement() {
        if replacementFeedback != nil, replacementResult == nil { replacementFeedback = nil }
        guard let context = replacementContext else { return }
        guard context.target == selectionRequest, context.revision == documentRevision else {
            if isReplacementPreview { replacePreview(nil, accepting: nil) }
            replacementContext = nil
            return
        }
        guard context.updatesPreview, context.input != replacementInput else { return }
        proposeReplacement()
    }

    private func finishReplacement(_ request: ReplacementFeedback?, state: ReplacementFeedback.State) {
        guard let request, replacementFeedback?.id == request.id else { return }
        guard request.input == replacementInput, request.target == selectionRequest else {
            replacementFeedback = nil
            return
        }
        var result = request
        result.revision = documentRevision
        result.state = state
        replacementFeedback = result
    }

    package func chooseReplacementSource(_ identifier: String) {
        guard let existing = BlockConditionSet(expression: materialModel.replacement.filterExpression) else {
            statusModel.showActionError("Clear the preserved source conditions before choosing a new source")
            return
        }
        if materialModel.replaceAll { materialModel.replaceMatch = .exactState }
        var source = BlockConditionSet()
        source.included = [identifier]
        source.height = existing.height
        setReplacementSourceExpression(source.expression)
    }

    package func sampleReplacementSource() {
        guard !busy, preview == nil || isReplacementPreview, let p = cornerA else { return }
        let target = selectionRequest
        prepareAction("Sample replacement source") { document, id in
            try await Self.material(at: p, document: document, id: id)
        } receive: { state in
            guard self.selectionRequest == target else { return }
            self.chooseReplacementSource(state.identifier)
        }
    }

    package func propose(erase: Bool, replace: Bool = false, label suppliedLabel: String? = nil) {
        _ = propose(
            erase: erase, replace: replace, label: suppliedLabel, material: replace ? materialModel.replacement.editInput : materialModel.editInput,
            clearInside: selectionModel.shape == .shell && materialModel.replacement.clearInside ? true : nil)
    }

    private func propose(
        erase: Bool, replace: Bool, label suppliedLabel: String?, material: MaterialEditInput, clearInside: Bool?, preservingMaterialProperties: Bool = false
    ) -> Bool {
        guard selectedEntity == nil else {
            statusModel.message = "Select blocks to fill, replace or erase; use Properties in the Selection menu to edit entity data"
            return false
        }
        guard !busy, let selection else { return false }
        do {
            try selection.validateEdit()
            selectionModel.picking.cancel()
            var edit = try material.edit(in: selection, erase: erase, manual: erase)
                .selecting(selection, shape: selectionModel.shape, cells: selectedCells, thickness: selectionModel.thickness)
                .clearingInside(!erase && clearInside == true)
            if !erase {
                materialModel.recentMaterials = Array(
                    ([edit.state.identifier] + materialModel.recentMaterials.filter { $0 != edit.state.identifier }).prefix(12))
                preferences?.recentMaterials = materialModel.recentMaterials
            }
            var label = suppliedLabel
            if replace {
                let match =
                    try materialModel.replaceMatch == .exactState
                    ? BlockCatalog.resolve(materialModel.replaceIdentifier) : BlockState(identifier: materialModel.replaceIdentifier)
                if materialModel.replaceMatch == .exactState {
                    edit = try edit.filtered(matching: match, predicate: edit.predicate)
                } else {
                    edit = try edit.filtered(predicate: .all([edit.predicate, .name(match.name)]))
                }
                func name(_ state: BlockState) -> String {
                    let title = state.name.hasPrefix("minecraft:") ? ObjectNames.display(state.name) : state.name
                    let properties = state.properties.keys.sorted().map { $0 + "=" + state.properties[$0]! }.joined(separator: ",")
                    return title + (properties.isEmpty ? "" : " [" + properties + "]")
                }
                let source =
                    materialModel.replaceMatch == .exactState
                    ? try BlockState(identifier: materialModel.replaceIdentifier) : BlockState(name: match.name, properties: [:])
                let target = try BlockState(identifier: material.identifier)
                label = "Replace \(name(source)) → \(name(target)) · \(materialModel.replaceMatch.rawValue)"
            }
            if replace || preservingMaterialProperties, materialModel.replaceMatch == .material {
                edit = try edit.replacingMaterial(with: BlockState(identifier: material.identifier))
            }
            let proposal = EditProposal.edit(edit, label: label)
            _ = try proposal.validatedEdits()
            placement.freezeStamping()
            return submit(
                proposal, immediately: brushModel.applyImmediately, preparation: nil, accepting: nil, replacementClearInside: erase ? nil : clearInside)
        } catch {
            fail(error, replace ? "Replace" : erase ? "Erase" : "Fill", selection: selection)
            return false
        }
    }

    package func apply() {
        guard !busy else { return }
        if brushModel.strokeActive {
            guard canApplyReleasedStroke else { return }
            finishPreparedStroke()
        }
        if blockTransform.isUnchanged {
            replacePreview(nil, accepting: nil)
            statusModel.message = "No changes · Original selection kept"
            return
        }
        guard canApplyPreview else { return }
        if placement.pendingCursor != nil, preview?.isPlacement == true {
            confirmPlacement(immediately: true, reviewCorrection: !brushModel.applyImmediately)
            return
        }
        guard submitPreview(immediately: true) else { return }
        placement.freezeStamping()
        placement.freezePlacement()
    }

    @discardableResult package func submitPreview(immediately: Bool) -> Bool {
        guard entityMotion?.following != true, !waitsForMovedStructurePreview, replacementIsCurrent, previewFailure == nil,
            !previewNeedsPreparation || previewWork.running, let preview
        else { return false }
        if placement.pendingCursor != nil, preview.isPlacement {
            guard canApplyPreview, !busy, !placement.confirming else { return false }
            confirmPlacement(immediately: immediately, reviewCorrection: immediately && !brushModel.applyImmediately)
            return true
        }
        if preview.isPlacement, placementNeedsPreparation { return false }
        return submit(
            preview, immediately: immediately, preparation: previewGeneration, accepting: previewDataInput,
            replacementClearInside: isReplacementPreview ? replacementContext?.input.clearInside : nil)
    }

    @discardableResult package func submit(_ proposal: EditProposal, immediately: Bool, accepting draft: NBTEditInput.Snapshot? = nil) -> Bool {
        submit(proposal, immediately: immediately, preparation: nil, accepting: draft)
    }

    package func submitStampHint(at point: SIMD3<Double>, matching edit: RegionEdit? = nil) -> Bool {
        guard preview == nil, let hint = placement.hint(at: point), presentedPreview?.generation == previewGeneration,
            presentedPreview?.edit != nil
        else { return false }
        if let edit, edit.preserveEntityIDs {
            guard case .edit(let hinted, _, _) = hint, hinted.clipboard?.entities == edit.clipboard?.entities else { return false }
        }
        return submit(hint, immediately: true, preparation: previewGeneration, accepting: nil)
    }

    private func submit(
        _ proposal: EditProposal, immediately: Bool, preparation: UInt64?, accepting draft: NBTEditInput.Snapshot?, replacementClearInside: Bool? = nil
    ) -> Bool {
        guard !busy, !brushModel.strokeActive else { return false }
        do {
            let edits = try proposal.validatedEdits()
            if draft == nil, objectModel.dataInput.isDirty { resetBlockInspection() }
            if immediately {
                commit(proposal, edits: edits, preparation: preparation, accepting: draft, replacementClearInside: replacementClearInside)
            } else {
                replacePreview(proposal, accepting: draft)
                statusModel.message = "\(proposal.label) · Apply to accept, Cancel to keep the original"
            }
            return true
        } catch {
            fail(error)
            return false
        }
    }

    private func commit(
        _ proposal: EditProposal, edits: [RegionEdit], preparation generation: UInt64?, accepting draft: NBTEditInput.Snapshot?, replacementClearInside: Bool?
    ) {
        let prepared = preparedEdit(generation: generation)
        let bounds = edits.filter { $0.changesBlocks && $0.clipboard?.isEntityOnly != true }.map(\.selection)
        let brushFeedback =
            isolation != nil && !isolationTracksSelection && proposal.brush
            ? BrushStrokeFeedback(outline: strokeOutline, stampBounds: structureStrokeBounds, entities: entityStrokePreview) : nil
        let work: @Sendable (WorldDocument, UUID) async throws -> DocumentChange = { [weak self] document, id in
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
        case .createColumns(let selection):
            perform(label: proposal.label) { document, id in try await document.createColumns(selection, id: id) }
        case .entity(let plan):
            perform(label: proposal.label, selecting: .entity(plan.after), accepting: draft, work)
        case .entityGroup(let plan):
            perform(label: proposal.label, selecting: plan.after.map(SelectionAfterEdit.group) ?? .clear, accepting: draft, work)
        case .placement(let plan):
            let retained =
                !placement.pinnedCopy && paintClipboard != nil && brushModel.pointerTool == .paint && plan.source == nil
                    && plan.repeatCount == 1
                ? proposal : nil
            let entity = proposal.displayedEntity
            let selection = entity.map(SelectionAfterEdit.entity) ?? (proposal.showsBlockBounds ? .blocks(plan.extent) : .unchanged)
            perform(
                label: proposal.label, retaining: retained, selecting: selection, showing: bounds, work)
        case .stamps:
            perform(label: proposal.label, showing: bounds, brushFeedback: brushFeedback, work)
        case .edit(let edit, _, _):
            let entity = !proposal.showsBlockBounds && !edit.removeEntities ? proposal.displayedEntity : nil
            let clearInside = replacementClearInside ?? (edit.clearInside ? true : nil)
            perform(
                label: proposal.label, selecting: entity.map(SelectionAfterEdit.entity) ?? .unchanged, accepting: draft, showing: bounds,
                erasing: proposal.erase, replacementClearInside: clearInside, brushFeedback: brushFeedback, work)
        }
    }

    private func preparedEdit(generation: UInt64?) -> PreparedDocumentEdit? {
        guard let generation, generation == previewGeneration, presentedPreview?.generation == generation, presentedPreview?.awaitingSurface != true else {
            return nil
        }
        return presentedPreview?.edit
    }

    private var placementNeedsPreparation: Bool {
        if placement.awaitingTarget { return true }
        if placementReviewGeneration == previewGeneration { return preparedEdit(generation: previewGeneration) == nil }
        return presentedPreview?.generation == previewGeneration && presentedPreview?.awaitingSurface == true
    }

    package var scenePreviewFeedback: String? {
        guard let preview else { return nil }
        if preview.isPlacement, placement.pendingCursor != nil || placement.awaitingTarget {
            return previewDetail.isEmpty ? "Checking placement surface…" : previewDetail
        }
        let edit = preparedEdit(generation: previewGeneration)
        let clearance = edit?.clearedBlockCount.flatMap { count -> String? in
            guard count > 0 else { return nil }
            return count == 1 ? "Clears 1 block" : "Clears \(count.formatted()) blocks"
        }
        if preview.isPlacement, placementReviewGeneration == previewGeneration, previewFailure == nil {
            guard let edit else { return "Position updated · Preparing preview…" }
            guard edit.hasChanges else { return "Position updated · No changes to apply" }
            return "Position updated · Review and Apply" + (clearance.map { " · " + $0 } ?? "")
        }
        return clearance
    }
    private var replacementIsCurrent: Bool {
        guard let context = replacementContext, context.preview == previewHistoryID else { return true }
        return context.input == replacementInput && context.target == selectionRequest && context.revision == documentRevision
    }

    package var previewHasNoChanges: Bool {
        _ = previewDetail
        guard let preview, previewFailure == nil, replacementIsCurrent, !preparingGroupMove, !blockTransform.isRunning,
            placement.pendingCursor == nil || !preview.isPlacement, !hasGenerationPreview || generationModel.isCurrent,
            let edit = preparedEdit(generation: previewGeneration)
        else { return false }
        return !edit.hasChanges
    }

    package var canApplyPreview: Bool {
        guard entityMotion?.following != true, !brushModel.strokeActive || canApplyReleasedStroke, !waitsForMovedStructurePreview, replacementIsCurrent,
            !waitsToApplyBrushPreview || !previewNeedsPreparation,
            !previewNeedsPreparation || previewWork.running
        else { return false }
        if hasGenerationPreview {
            guard generationModel.isCurrent, preparedEdit(generation: previewGeneration) != nil else { return false }
        }
        guard !preparingGroupMove else { return false }
        guard blockTransform.canApply else { return false }
        guard let preview, !placement.confirming, !placement.drawingStructureStroke else { return false }
        if let previewDataInput {
            guard objectModel.dataInput.matches(previewDataInput) else { return false }
        }
        if placement.pendingCursor != nil, preview.isPlacement { return true }
        if preview.isPlacement, placementNeedsPreparation { return false }
        guard previewFailure == nil else { return false }
        if case .quarantineRemoval = preview { return preparedEdit(generation: previewGeneration) != nil }
        return !previewHasNoChanges
    }
    package var playerPreview = false { didSet { if playerPreview { closeHistoryInspection() } } }
    package var canNavigateHistory: Bool {
        !retired && !busy && !preparingGroupMove && historyReadiness?.isPending != true && !playerPreview && entityMotion?.following != true
            && !brushModel.strokeActive && !placement.reading
            && !placement.drawingStructureStroke && !blockTransform.isRunning && !gestureQueue.pending
    }

    package func undo() { navigateHistory(offset: -1) }
    package func redo() { navigateHistory(offset: 1) }

    package func restoreHistory(to index: Int) {
        navigateHistory(target: index)
    }
    package func undoOnlyHistory(_ entry: HistoryEntry) { changeOnlyHistory(entry, direction: .undo) }
    package func changeOnlyHistory(_ entry: HistoryEntry, direction: HistoryCompensation.Direction) {
        navigateHistory(only: (entry, direction))
    }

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
        let revision = documentRevision
        runHistory("Clear history", message: "Clearing history…", cancelled: "History clearing cancelled") { [self] id in
            let history = try await document.clearHistory(revision: revision, id: id)
            editHistory.reset(to: history)
            await refreshStatus()
            statusModel.message = "History cleared · Current changes kept"
        }
    }

    private func navigateHistory(
        target: Int? = nil, offset: Int = 0, only: (entry: HistoryEntry, direction: HistoryCompensation.Direction)? = nil
    ) {
        guard canNavigateHistory else {
            if only != nil { statusModel.historyFailure = "Finish the current edit or preview first" }
            return
        }
        if only == nil {
            let index = target ?? editHistory.cursor + offset
            guard (0...editHistory.presentation.entries.count).contains(index), index != editHistory.cursor else { return }
        }
        closeHistoryInspection()
        selectionModel.picking.cancel()
        let command = only?.direction.title ?? (target == nil ? (offset < 0 ? "Undo" : "Redo") : "History")
        let message = command == "Undo" ? "Undoing…" : command == "Redo" ? "Redoing…" : "Updating history…"
        runHistory(command, message: message, cancelled: "History navigation cancelled") { [self] id in
            try Task.checkCancellation()
            await refreshStatus()
            try Task.checkCancellation()
            if let (entry, direction) = only {
                try await editHistory.changeOnly(entry, direction: direction, document: document, id: id) { [self] change in
                    releaseHistoryPreview()
                    await refreshStatus(searching: change.affected)
                    await changed(change)
                }
                releaseHistoryPreview()
                await refreshStatus()
                statusModel.message = direction.label(for: entry.label) + " · later independent actions kept"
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
                releaseHistoryPreview()
                await refreshStatus(searching: change.affected)
                await changed(change)
            }
            releaseHistoryPreview()
            await refreshStatus()
            statusModel.message = label + count
        }
    }

    private func releaseHistoryPreview() {
        guard preview != nil || blockTransform.active else { return }
        let pinnedCopy = placement.pinnedCopy
        let followsCursor = placement.followsCursor
        placement.freezeStamping()
        placement.freezePlacement()
        placement.pinnedCopy = pinnedCopy
        placement.followsCursor = followsCursor
        blockTransform.cancel()
        replacePreview(nil, accepting: nil)
    }

    private func runHistory(
        _ command: String, message: String, cancelled: String, work: @escaping @MainActor (UUID) async throws -> Void
    ) {
        let initialCursor = editHistory.cursor
        statusModel.historyFailure = nil
        statusModel.message = message
        operations.start(
            kind: .history, command: command, screen: structure == nil ? "World" : "Structure", revision: documentRevision,
            work: { _, id in try await work(id) }
        ) { [self] result in
            updateHistoryStatus()
            if case .failure(let error) = result {
                let interruption =
                    editHistory.cursor == initialCursor
                    ? nil : "History stopped at action \(editHistory.cursor) of \(editHistory.presentation.entries.count); completed steps were kept"
                if error is CancellationError {
                    statusModel.message = interruption ?? cancelled
                } else {
                    fail(error, interruption)
                    statusModel.historyFailure = statusModel.actionError
                }
            }
        }
    }

    package func updateHistoryStatus() {
        statusModel.canUndo = editHistory.canUndo
        statusModel.canRedo = editHistory.canRedo
        let history = editHistory.presentation
        if statusModel.historyFailure != nil, history != statusModel.history { statusModel.historyFailure = nil }
        statusModel.history = history
    }

    package func cancel() {
        if cancelActiveStroke() { return }
        if closeHistoryInspection() { return }
        cancelGroupMovement()
        clipboardTicket &+= 1
        if fileSelection.running {
            operations.cancelPreparation()
            fileSelection.cancel()
            cancelFileChoice()
            statusModel.fileMessage = preparingFile ? "Cancelling file operation…" : "File selection cancelled"
            return
        }
        if let historyOperation = operations.cancelHistory() {
            Task { _ = await operations.cancel(historyOperation) }
            statusModel.message = "Cancelling history navigation…"
            return
        }
        blockTransform.cancel()
        placement.freezeStamping()
        if brushModel.strokeActive || strokeOutline != nil {
            cancelStroke()
        } else if preparing {
            operations.cancelPreparation()
            if hasGenerationPreview { replacePreview(nil, accepting: nil) }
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
            replacePreview(nil, accepting: nil)
            selectionModel.picking.cancel()
            statusModel.message = isStamping ? structureStampHint : "Preview cancelled"
        }
    }

    package func copy(_ intent: CopyIntent = .copy) {
        if intent == .copy, let reason = copyUnavailable {
            statusModel.showActionError(reason)
            return
        }
        if let virtualStructure {
            guard intent == .copy else {
                statusModel.showActionError("A virtual structure has no source blocks to move; use Copy and Paste")
                return
            }
            if trimCopyMargins {
                replacePreview(nil, accepting: nil)
                preparePlacementClipboard(trimOnly: true)
            } else {
                copyVirtualStructure(virtualStructure)
            }
            return
        }
        guard !busy, selection != nil, let request = selectionRequest else { return }
        if intent == .move, let reason = selectionCaptureUnavailable {
            statusModel.showActionError(reason)
            return
        }
        placement.freezeStamping()
        placement.freezePlacement()
        let ticket: UInt64
        if intent == .copy {
            clipboardWillCopy?()
            ticket = beginClipboardRead()
        } else {
            ticket = clipboardTicket
        }
        let trimMargins = intent == .copy && trimCopyMargins && request.entity == nil
        let files = files
        prepareAction(intent == .copy ? "Copy" : "Move") { document, id in
            let captured = try await document.copy(request, id: id, retainingSource: intent == .move)
            let copied: TrimmedClipboard
            if trimMargins {
                copied = try await files.runCancellable { check in try PlacementCleanup.trim(captured.value, check: check) }
            } else {
                copied = TrimmedClipboard(value: captured.value, offset: .zero)
            }
            return (captured, copied)
        } receive: { [self] result in
            let (captured, copied) = result
            guard ticket == clipboardTicket else { return }
            receiveCopy(captured, copied: copied, request: request, intent: intent)
        }
    }

    private func copyVirtualStructure(_ virtual: VirtualStructure) {
        clipboardWillCopy?()
        publishCopy(virtual.value, origin: virtual.origin)
        statusModel.message = "Virtual structure copied · choose a destination, then Paste"
    }

    private func receiveCopy(_ captured: CapturedSelection, copied: TrimmedClipboard, request: SelectionRequest, intent: CopyIntent) {
        let value = copied.value
        replacePreview(nil, accepting: nil)
        switch intent {
        case .copy:
            publishCopy(value, origin: request.selection.lower + copied.offset, sourceSelection: request)
            if request.entity == nil {
                statusModel.message = "Copied blocks, block entities and creatures"
            } else {
                statusModel.message = "Copied the selected entity"
            }
        case .move:
            placement.anchor = .zero
            placement.followsCursor = true
            let plan = PlacementPlan(
                clipboard: value, origin: request.selection.lower, source: captured,
                blocks: !value.isEntityOnly, creatures: true)
            replacePreview(.placement(plan), accepting: previewDataInput)
            statusModel.message = "Move the preview, click to fix its position, then Apply"
        }
    }

    package func paste(stamping: Bool = false, followCursor: Bool = true, label: String? = nil) {
        guard !retired, !busy, clipboard != nil else { return }
        do {
            try preparePlacement(
                stamping: stamping, followCursor: followCursor, options: pasteOptions,
                label: label)
        } catch { fail(error) }
    }

    func preparePlacement(
        stamping: Bool, followCursor: Bool, options: PasteOptions = PasteOptions(), origin: BlockPosition? = nil, label: String? = nil
    ) throws {
        let destination: PreparedPaste.Destination = stamping ? .brush : .position(followsCursor: followCursor, pinned: false)
        if let paste = try stagedPaste(options, destination: destination, origin: origin, label: label) { installPaste(paste) }
    }

    package func prepareClipboardPaste(
        atOriginalPosition: Bool, incoming: (value: BlockClipboard, anchor: BlockPosition)? = nil
    ) throws -> PreparedPaste? {
        if atOriginalPosition {
            guard let origin = clipboardOrigin else { return nil }
            return try stagedPaste(pasteOptions, destination: .position(followsCursor: false, pinned: true), origin: origin)
        }
        let options = incoming == nil ? pasteOptions : PasteOptions()
        let destination: PreparedPaste.Destination = options.copies == 1 ? .brush : .cursor
        return try stagedPaste(options, destination: destination, incoming: incoming)
    }

    private func stagedPaste(
        _ options: PasteOptions, destination: PreparedPaste.Destination, origin: BlockPosition? = nil, label: String? = nil,
        incoming: (value: BlockClipboard, anchor: BlockPosition)? = nil
    ) throws -> PreparedPaste? {
        let prepared = incoming == nil ? preparedClipboardPaste : nil
        guard let content = prepared?.content ?? (incoming?.value ?? clipboard).map(PlacementContent.init) else { return nil }
        let anchor = prepared?.anchor ?? incoming?.anchor ?? clipboardAnchor
        let start = origin ?? (cornerA ?? virtualStructure?.origin ?? .zero) - anchor
        let blocks = options.blocks ?? !content.isEntityOnly
        let creatures = options.creatures ?? true
        var applied = options
        if case .brush = destination {
            applied.copies = 1
            applied.step = .zero
        }
        let validatesPosition: Bool = if case .position = destination { true } else { false }
        let plan = try applied.applying(
            to: PlacementPlan(content: content, origin: start, blocks: blocks, creatures: creatures, label: label), validatingPosition: validatesPosition)
        guard !plan.needsContents else { throw WorldError.invalid("Prepare the enabled placement contents first") }
        let stamp = StampPlacement(
            content: content, anchor: anchor, predicate: plan.predicate, includeAir: options.includeAir, label: label ?? "Paste")
        if !validatesPosition { try stamp.validateFootprint(blocks: blocks, creatures: creatures, copies: applied.copies) }
        return PreparedPaste(
            plan: plan, stamp: stamp, options: options, destination: destination,
            spacing: prepared?.spacing ?? min(512, max(1, max(content.clipboard.size.x, content.clipboard.size.z))),
            rotationAxis: prepared?.rotationAxis ?? .y, mirrorAxis: prepared?.mirrorAxis ?? .x)
    }

    package func installPaste(_ paste: PreparedPaste) {
        let plan = paste.plan
        if case .brush = paste.destination {
            installStamp(paste.stamp, blocks: plan.blocks, creatures: plan.creatures)
        } else {
            placement.freezeStamping()
            placement.freezePlacement()
            placement.stamp = paste.stamp
            placement.anchor = paste.stamp.anchor
            switch paste.destination {
            case .cursor:
                placement.awaitingTarget = true
                placement.followsCursor = true
            case .position(let followsCursor, let pinned):
                placement.awaitingTarget = false
                placement.followsCursor = followsCursor
                placement.pinnedCopy = pinned
            case .brush: break
            }
            blockTransform.cancel()
            replacePreview(.placement(plan), accepting: nil)
            statusModel.message =
                brushModel.applyImmediately
                ? "Move the preview, then click to place · Undo reverses the placement" : "Move the preview, click to fix its position, then Apply"
        }
        pasteOptions = paste.options
        placement.options = paste.options
        if case .brush = paste.destination {
            placement.options.copies = 1
            placement.options.step = .zero
        }
        placement.spacing = paste.spacing
        transformAxis = paste.rotationAxis
        mirrorAxis = paste.mirrorAxis
        _ = placement.setContents(blocks: plan.blocks, creatures: plan.creatures)
    }

    @discardableResult package func movePreview(to point: BlockPosition) -> Bool {
        guard !busy, var plan = preview?.placement else { return false }
        if plan.origin == point, !placement.awaitingTarget { return true }
        do {
            plan.origin = point
            let moved = EditProposal.placement(plan)
            _ = try moved.validatedEdits()
            placement.awaitingTarget = false
            replacePreview(.placement(blockTransform.relocate(plan)), accepting: previewDataInput)
            return true
        } catch {
            fail(error)
            return false
        }
    }

    package func transform(mirror: Bool, quarters: Int = 1) {
        if !isStamping, preview?.placement?.isEntityOnly != true, preview?.isPlacement == true || selection != nil {
            blockTransform.transform(around: mirror ? mirrorAxis : transformAxis, mirror: mirror, quarters: quarters, in: self)
            blockTransform.finish(in: self)
            return
        }
        guard !busy else { return }
        let original: PlacementPlan
        if let plan = preview?.placement {
            original = plan
        } else if let stamp = placement.stamp {
            original = PlacementPlan(content: stamp.content, origin: .zero, blocks: placement.blocks, creatures: placement.creatures)
        } else if let clipboard {
            original = PlacementPlan(clipboard: clipboard, origin: .zero)
        } else {
            return
        }
        let cursor = placement.pendingCursor
        placement.freezeStamping(preservingPreview: true)
        let transform = BlockTransform(axis: mirror ? mirrorAxis : transformAxis, mirror: mirror, allowLoss: !mirror)
        let allowed = allowedStates
        let files = files
        let originalAnchor = placementAnchor
        let followsCursor = placement.followsCursor
        let ticket = clipboardTicket
        placement.freezePlacement()
        let count = mirror ? 1 : (quarters % 4 + 4) % 4
        prepareAction(mirror ? "Mirror" : "Rotate") { _, _ in
            try await files.runCancellable { check in
                var result = original
                var anchor = originalAnchor
                for _ in 0..<count {
                    try check()
                    anchor = transform.point(anchor, size: result.clipboard.size)
                    result = try result.transformed(transform, allowed: allowed, check: check)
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
                if plan.isEntityOnly { plan = try plan.movingEntity(to: position) }
                let current = EditProposal.placement(plan)
                _ = try current.validatedEdits()
                proposal = current
            }
            try self.placement.transformStamp(content: transformed.content, anchor: anchor)
            self.blockTransform.cancel()
            if let virtual = self.virtualStructure {
                self.virtualStructure = VirtualStructure(value: result, name: virtual.name, origin: virtual.origin)
                self.projections.showVirtual(result)
            }
            if self.placement.stamp == nil, proposal == nil {
                self.installStamp(
                    StampPlacement(content: transformed.content, anchor: anchor, predicate: original.predicate, includeAir: original.includeAir),
                    blocks: original.blocks, creatures: original.creatures)
            }
            self.placement.anchor = anchor
            if let proposal {
                self.replacePreview(proposal, accepting: self.previewDataInput)
                self.placement.followsCursor = followsCursor
                if followsCursor, let cursor { self.trackPlacement(cursor.ray) }
            }
            self.statusModel.message =
                self.isStamping
                ? (self.brushModel.applyImmediately ? "Placement transformed · click to place" : "Placement transformed · click to preview a copy")
                : "Placement transformed · Apply to accept"
        }
    }

    package func selectConnected() {
        guard !busy, let selection, let start = cornerA else { return }
        let region: BlockSelection
        if selectionModel.connectedPlanar {
            let axis = selectionModel.connectedPlaneAxis
            region = BlockSelection(selection.lower.replacing(axis, with: start[axis]), selection.upper.replacing(axis, with: start[axis]))
        } else {
            region = selection
        }
        prepareClipboard("Select connected", region: region, includingEntities: false) { value, check in
            try value.connected(from: start, in: region, plane: nil, check: check)
        } receive: { cells in
            self.selectionModel.shape = .box
            self.selectionModel.thickness = 1
            self.selectedCells = cells
            self.replacePreview(nil, accepting: nil)
            self.statusModel.message = "Selected \(cells.count.formatted()) connected blocks matching corner A's exact state"
        }
    }

    nonisolated private static func material(at p: BlockPosition, document: WorldDocument, id: UUID) async throws -> BlockState {
        let value = try await document.copy(BlockSelection(p, p), id: id)
        guard let state = value.state(BlockPosition.zero), !state.isOmitted else { throw WorldError.invalid("This cell is omitted from the structure") }
        return state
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
        guard !retired, !busy, let bounds = documentBounds else { return }
        if virtualStructure != nil { clear() }
        if selectionModel.shape != .box { selectionModel.shape = .box }
        select(bounds)
        statusModel.message = "Selected the whole structure"
    }

    package func retainClipboard(_ value: BlockClipboard?, origin: BlockPosition? = nil, sourceSelection: SelectionRequest? = nil) {
        clipboard = value
        clipboardAnchor = BlockPosition.zero
        copiedSelection = value == nil ? nil : sourceSelection
        clipboardOrigin = value == nil ? nil : origin
        pasteOptions = PasteOptions()
    }

    func publishCopy(_ value: BlockClipboard, origin: BlockPosition?, sourceSelection: SelectionRequest? = nil) {
        retainClipboard(value, origin: origin, sourceSelection: sourceSelection)
        clipboardCopied?(value, nil)
    }

    package func beginClipboardRead() -> UInt64 {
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

    package func fail(_ error: Error, _ context: String? = nil, selection area: BlockSelection? = nil) {
        var context = context ?? ""
        if let area {
            if !context.isEmpty { context += " · " }
            context += "selection (\(area.lower.x), \(area.lower.y), \(area.lower.z)) to (\(area.upper.x), \(area.upper.y), \(area.upper.z))"
        }
        let text = context.isEmpty ? error.localizedDescription : "\(context): \(error.localizedDescription)"
        statusModel.showActionError(text)
        issues?.report(text, code: error is WorldError ? "operation.rejected" : "operation.failed", operation: operations.diagnosticID)
    }

    package func fileAction(
        _ text: String, kind: EditingOperations.FileKind = .write, afterChange: Bool = false, updatesStatus: Bool = true, reportsFailure: Bool = true,
        completed: @escaping @MainActor (Error?) -> Void = { _ in }, work: @escaping @MainActor () async throws -> Void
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
                    if updatesStatus { statusModel.fileMessage = "File operation cancelled" }
                    issues?.action(text, status: "Cancelled", started: started, details: ["operation_id": operations.diagnosticID ?? ""])
                } else {
                    let message = error.localizedDescription
                    if reportsFailure { statusModel.fileMessage = message }
                    issues?.report(
                        "\(text.replacingOccurrences(of: "…",with: "")) failed: \(message)", code: "file.failed",
                        operation: operations.diagnosticID)
                    issues?.action(
                        text, status: "Failed", started: started, details: ["operation_id": operations.diagnosticID ?? "", "error": message])
                }
            } else {
                issues?.action(text, status: "Done", started: started, details: ["operation_id": operations.diagnosticID ?? ""])
            }
            completed(error)
        }
    }

    package enum SelectionAfterEdit: Sendable {
        case unchanged
        case clear
        case entity(WorldEntity)
        case blocks(BlockSelection)
        case group(EntitySelection)
    }

    package func perform(
        label: String? = nil, retaining retained: EditProposal? = nil, selecting selectionAfterEdit: SelectionAfterEdit = .unchanged,
        accepting draft: NBTEditInput.Snapshot? = nil, showing bounds: [BlockSelection] = [], erasing: Bool = false, replacementClearInside: Bool? = nil,
        brushFeedback: BrushStrokeFeedback? = nil,
        _ work: @escaping @Sendable (WorldDocument, UUID) async throws -> DocumentChange
    ) {
        guard !busy else { return }
        let replacement = replacementFeedback?.state == .preparing ? replacementFeedback : nil
        if replacement == nil { replacementFeedback = nil }
        let clipboardGeneration = clipboardTicket
        let paintContent = placement.contentID
        selectionModel.picking.cancel()
        statusModel.message = "Reading the required blocks…"
        let label = label ?? preview?.label ?? "Edit"
        let area = preview?.extent ?? selection
        let started = issues?.enabled == true ? ProcessInfo.processInfo.systemUptime : 0
        let region =
            issues?.enabled == true ? selection.map { "\($0.lower.x),\($0.lower.y),\($0.lower.z):\($0.upper.x),\($0.upper.y),\($0.upper.z)" } ?? "" : ""
        let selectionBefore = selectionModel.snapshot
        previewWork.cancel()
        operations.start(
            kind: .change, command: label, screen: structure == nil ? "World" : "Structure", revision: documentRevision,
            work: { document, id in
                try Task.checkCancellation()
                return try await work(document, id)
            },
            recordChange: { [self] change in
                if let draft {
                    objectModel.dataInput.accept(draft)
                    statusModel.clearDataError()
                }
                return change.revision
            }
        ) { [self] result in
            switch result {
            case .success(let change):
                let acceptedRender = change.commandID.flatMap { command in
                    presentedPreview?.edit?.identifier == command ? presentedPreview?.render : nil
                }
                let brushFeedback = change.affected.isEmpty ? nil : brushFeedback
                if let brushFeedback {
                    let feedback = acceptedRender == nil && !brushFeedback.isEmpty ? brushFeedback : nil
                    acceptedIsolationStroke = (feedback, change.revision)
                }
                if let acceptedRender {
                    presentedPreview?.acceptedRevision = change.revision
                    await acceptPreview(acceptedRender, change, erasing)
                } else if brushFeedback?.isEmpty == false {
                    await acceptBounds([], change, erasing)
                } else if !bounds.isEmpty {
                    await acceptBounds(bounds, change, erasing)
                }
                let shape = presentedPreview?.shape
                switch selectionAfterEdit {
                case .unchanged: break
                case .clear:
                    selectionModel.selected = EditingSelectionState()
                case .entity(let entity):
                    if let point = try? EntityTree.block(entity.data) {
                        let identity = change.placedEntityID ?? EntityIdentity(entity.data)
                        let current =
                            identity.flatMap { identity in change.view.entities[point.column]?.first { EntityIdentity($0.data) == identity } } ?? entity
                        assignSelection(a: point, b: point, entity: current)
                        selectionModel.selectedShape = shape
                    }
                case .blocks(let blocks):
                    assignSelection(a: blocks.lower, b: blocks.upper)
                case .group(let group):
                    selectionModel.selected = EditingSelectionState(group: group)
                }
                await refreshStatus(searching: change.affected)
                let entry = statusModel.history.entries.first { $0.index == statusModel.history.cursor && $0.label == change.label }
                statusModel.message = entry?.summary ?? change.label
                await changed(change)
                let followup =
                    clipboardTicket == clipboardGeneration && placement.contentID == paintContent && paintClipboard != nil
                        && brushModel.pointerTool == .paint ? retained : nil
                replacePreview(followup, accepting: previewDataInput)
                finishReplacement(replacement, state: change.affected.isEmpty ? .unchanged : .accepted(entry?.summary ?? change.label))
                if change.changedBlocks > 0 {
                    let retained = editHistory.recordSelection(
                        before: selectionBefore, after: selectionModel.snapshot,
                        replacement: replacementClearInside.map { clearInside in
                            .init(clearInside: clearInside) { [weak self] in self?.materialModel.replacement.clearInside = $0 }
                        }
                    ) { [weak self] snapshot in
                        self?.selectionModel.restore(snapshot)
                    }
                    if !retained {
                        statusModel.showActionError("The content change is in history. Its prior selection exceeded the history memory limit and was released.")
                    }
                    updateHistoryStatus()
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
                gestureQueue.cancel()
                if error is CancellationError {
                    statusModel.message = "Cancelled; no blocks changed"
                    issues?.action(label, status: "Cancelled", started: started, details: ["operation_id": operations.diagnosticID ?? ""])
                } else {
                    fail(error, label, selection: area)
                    issues?.action(
                        label, status: "Failed", started: started,
                        details: ["operation_id": operations.diagnosticID ?? "", "error": error.localizedDescription, "selection": region])
                }
                await refreshStatus()
                finishReplacement(replacement, state: error is CancellationError ? .cancelled : .failure(error.localizedDescription))
            }
        }
        if gestureQueue.pending { drainBrushGestures() }
    }

    package func finish(drainRendering: Bool = true) async {
        retire()
        isolationPresentation = nil
        acceptedIsolationStroke = nil
        await settleAcceptedChanges()
        statusModel.saveProgress?.finish(.cancelled)
        if drainRendering { await settleCurrentAction() }
        if previewCleanup == nil {
            let showPreview = showPreview
            previewCleanup = Task { _ = try? await showPreview(nil) }
        }
        if drainRendering { await previewCleanup?.value }
    }

    package func waitForAction() async {
        if strokeState.released { await waitForReleasedStroke() }
        await groupMoveWork.wait()
        await groupMoveFinish?.value
        await blockTransform.waitUntilIdle()
        await waitForOperationAndBrushPreview()
    }

    package func pauseBackgroundWork() {
        cancelActiveStroke()
        gestureQueue.cancel()
        cancelGroupMovement()
        strokeOutline = nil
        isolationWork.cancel()
        brushHoverWork.cancel()
        terrainHover = nil
        blockTransform.freeze()
        placement.freezePlacement()
        placement.freezeStamping(preservingPreview: true)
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

    package func settleAcceptedChanges(preservingChange: Bool = false) async {
        await operations.settleAcceptedChanges(preservingChange: preservingChange)
    }

    package func settleCurrentAction() async {
        await fileSelection.wait()
        await groupMoveWork.wait()
        await groupMoveFinish?.value
        await operations.settle()
    }

    package func retire() {
        closeHistoryInspection()
        guard !retired else { return }
        operations.retire()
        objectModel.dataInput.cancelInput()
        fileSelection.cancel()
        cancelFileChoice()
        cancelBackgroundWork()
        entityPreviewReuse = EntityPreview.Reuse()
        isolationGeometry = nil
        roomProjections?.update(nil)
        roomProjections = nil
    }

    package func acceptProposal(_ proposal: EditProposal) {
        if submit(proposal, immediately: brushModel.applyImmediately) { placement.freezeStamping() }
    }

    package func prepareProposal(_ label: String, work: @escaping @Sendable (BlockClipboard, @Sendable () throws -> Void) throws -> EditProposal) {
        prepareClipboard(label, work: work, receive: acceptProposal)
    }

    package func prepareClipboard<Value: Sendable>(
        _ label: String, region: BlockSelection? = nil, includingEntities: Bool = true,
        work: @escaping @Sendable (BlockClipboard, @Sendable () throws -> Void) throws -> Value,
        receive: @escaping @MainActor (Value) throws -> Void
    ) {
        guard !busy, let area = region ?? selection else { return }
        let files = files
        prepareAction(
            label, selection: area,
            work: { document, id in
                let value = try await document.copy(area, id: id, includingEntities: includingEntities)
                return try await files.runCancellable { check in try work(value, check) }
            }, receive: receive)
    }

    package func prepareAction<Value: Sendable>(
        _ label: String, updatesStatus: Bool = true, selection area: BlockSelection? = nil,
        work: @escaping @Sendable (WorldDocument, UUID) async throws -> Value,
        receive: @escaping @MainActor (Value) throws -> Void
    ) {
        guard !busy else { return }
        let area = area ?? selection
        selectionModel.picking.cancel()
        if updatesStatus { statusModel.message = "\(label)…" }
        operations.start(kind: .preparation, command: label, screen: structure == nil ? "World" : "Structure", revision: documentRevision, work: work) {
            [self] result in
            do { try receive(result.get()) } catch is CancellationError { statusModel.message = "\(label) cancelled" } catch {
                fail(error, label, selection: area)
            }
        }
    }
}

extension EditingSession {
    package func beginPreviewHistoryChange(_ label: String) {
        previewHistoryID = UUID()
        previewHistoryLabel = label
    }
    package var previewHistoryState: EditorPreviewState {
        EditorPreviewState(
            id: previewHistoryID, proposal: preview, virtual: virtualStructure, draft: previewDataInput, label: previewHistoryLabel,
            transform: blockTransform.historyState, generation: hasGenerationPreview ? generationModel.snapshot : nil, replacement: replacementContext)
    }

    package func restorePreviewHistory(_ state: EditorPreviewState) {
        previewWork.cancel()
        rotationWork.cancel()
        blockTransform.freeze()
        replacePreview(state.proposal, accepting: state.draft.map { objectModel.dataInput.capture($0.target) ?? $0 })
        virtualStructure = state.virtual
        previewHistoryID = state.id
        previewHistoryLabel = state.label
        if let generation = state.generation { generationModel.restore(generation) }
        blockTransform.restoreHistory(state.transform, in: self)
        replacementContext = state.replacement
        if let virtualStructure, preview == nil { projections.showVirtual(virtualStructure.value) }
    }
}
