import Foundation
import Combine
import AppKit
import UniformTypeIdentifiers

@MainActor final class EditingSession: ObservableObject {
    @Published private(set) var saveProgress: LoadingProgress?
    static let materials: [(String,BlockState)] = [
        ("Stone",BlockState(name: "minecraft:stone",properties: [:])),
        ("Dirt",BlockState(name: "minecraft:dirt",properties: [:])),
        ("Grass",BlockState(name: "minecraft:grass_block",properties: ["snowy":"false"])),
        ("Oak planks",BlockState(name: "minecraft:oak_planks",properties: [:])),
        ("Glass",BlockState(name: "minecraft:glass",properties: [:])),
        ("Water",BlockState(name: "minecraft:water",properties: ["level":"0"]))
    ]
    @Published private(set) var cornerA: BlockPosition? { didSet { selectionChanged() } }
    @Published private(set) var cornerB: BlockPosition? { didSet { selectionChanged() } }
    @Published private(set) var selectedEntity: WorldEntity? { didSet { selectionChanged() } }
    @Published var preview: FillPreview? { didSet { updatePreviewGeometry() } }
    @Published var virtualStructure: VirtualStructure?
    @Published var groundWallThickness = 1
    @Published var selectionFocusTicket = 0
    var entityShapes: EntityShapeCache?
    @Published var selectedShape: EntityShape?
    @Published var selectionState: BlockState?
    var selectionInfoTask: Task<Void,Never>?
    @Published var stampReading = false
    var stampTask: Task<Void,Never>?
    var stampRay: (ray: BlockRay,spaced: Bool)?
    var stampTicket = 0
    @Published var stampSpacing = 1
    @Published var selectionObject: NBT?
    @Published var previewDetail = ""
    var previewTask: Task<Void,Never>?
    var previewTicket: UInt64 = 0
    let previewPool = WorkPool(name: "Selection preview",count: 1)
    let showPreview: @Sendable (PreviewGeometry?,UInt64) async -> Void
    var busy: Bool { operations.busy }
    var fileBusy: Bool { operations.fileBusy }
    @Published private(set) var fileMessage = ""
    @Published var blockIdentifier = ""
    @Published var recentMaterials: [String]
    var matchingMaterials: [String] {
        let names = (try? BlockCatalog.shared.get().blocks.keys.sorted()) ?? []
        let search = blockIdentifier.lowercased().split(separator: "[").first.map(String.init) ?? ""
        return Array(names.filter { search.isEmpty || $0.contains(search) }.prefix(24))
    }
    func chooseMaterial(_ name: String) { blockIdentifier = name }
    @Published var morphologyRadius = 1
    @Published var analysisSummary = ""
    @Published var usedMaterials: [String] = []
    var exportMaterials: MaterialLibrary? { didSet { projections.materials = exportMaterials } }
    @Published var objectNBT = ""
    @Published private(set) var inspectedDataVersion = 0
    @Published var entitiesNBT = ""
    @Published var fragments: [FragmentItem] = []
    @Published var fragmentName = "Selection"
    @Published var fragmentTags = ""
    @Published var clipboardAnchor = BlockPosition(x: 0,y: 0,z: 0)
    @Published var nbtPath = "Items[0].Count"
    @Published var nbtValue = "64b"
    @Published var entitySummary = ""
    @Published var showsBlockInspector = false
    @Published var showsInventory = false
    @Published var showsCreatures = false
    var entityInspection: (request: SelectionRequest,revision: UInt64)?
    @Published private(set) var inspectedState = ""
    @Published private(set) var inspectedObject = false
    private var inspection: (point: BlockPosition,revision: UInt64)?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var history = DocumentHistory()
    private(set) var documentRevision: UInt64 = 0
    private(set) var documentBounds: BlockSelection?
    @Published var message = "Click a block or entity · Shift-click to extend"
    @Published var pointerTool: PointerTool = .select
    @Published var brushRadius = 1
    @Published var roundBrush = true
    @Published var strokeActive = false
    @Published var extrudeDistance = 1
    var stroke: BrushStroke?
    var strokeTool: PointerTool = .paint
    var strokeReleased = false
    var pendingRay: BlockRay?
    var strokeTask: Task<Void,Never>?
    var strokeTicket = 0
    @Published var materialIndex = 0
    @Published var replaceIndex = 0
    @Published var shape: SelectionShape = .box { didSet { selectionChanged() } }
    @Published var thickness = 1 { didSet { selectionChanged() } }
    @Published private(set) var placeBlocks = true
    @Published private(set) var placeCreatures = true
    var issues: IssueLog?
    @Published private(set) var clipboard: BlockClipboard?
    @Published var selectedCells: Set<BlockPosition>? { didSet { selectionChanged() } }
    @Published var filterExpression = ""
    @Published var mixture = ""
    @Published var mixtureSeed = 1
    @Published var gradient = "Random"
    @Published var includeAir = true
    @Published var followsCursor = false
    var placementRay: BlockRay?
    var placementTask: Task<Void,Never>?
    var placementTicket = 0
    @Published var keepPlacing = false
    @Published var transformAxis: BlockAxis = .y
    @Published var repeatCount = 1
    @Published var stepX = 0
    @Published var stepY = 0
    @Published var stepZ = 0
    @Published private(set) var structure: StructureSource?
    @Published private(set) var isDirty = false
    private let allowedStates: [String: [String: Set<String>]]
    let preferences: WorkspacePreferences
    let files = WorkPool(name: "Editor files",count: 1)
    @Published var pickingCorner: Bool?
    let document: WorldDocument
    let search: ObjectSearchSession
    let projections: ProjectionSession
    private let changed: @Sendable (DocumentChange) async -> Void
    private let operations: EditingOperations
    private var operationObservation: AnyCancellable?
    var picking: Task<Void,Never>?
    var pickRevision = 0
    private var clipboardTicket = 0
    private var operation: UUID? { operations.active?.id }
    private var preparing: Bool { operations.preparing }

    init(document: WorldDocument,structure: StructureSource? = nil,allowedStates: [String: [String: Set<String>]] = [:],preferences: WorkspacePreferences = WorkspacePreferences(),showPreview: @escaping @Sendable (PreviewGeometry?,UInt64) async -> Void = { _,_ in },changed: @escaping @Sendable (DocumentChange) async -> Void) {
        self.document = document; self.changed = changed; self.structure = structure; self.allowedStates = allowedStates; self.showPreview = showPreview
        self.preferences = preferences; recentMaterials = preferences.recentMaterials
        operations = EditingOperations(document: document)
        search = ObjectSearchSession(document: document)
        projections = ProjectionSession(document: document,preferences: preferences)
        operationObservation = operations.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    }
    var canCancel: Bool { !busy || operation != nil }
    var selection: BlockSelection? { cornerA.map { BlockSelection($0,cornerB ?? $0) } }
    var selectionRequest: SelectionRequest? { selection.map { SelectionRequest(selection: $0,shape: shape,cells: selectedCells,thickness: thickness,entity: selectedEntity) } }
    var selectedEntityBox: OutlineBox? { selectedEntity.flatMap(EntityBounds.box).map { OutlineBox(lower: $0.lower,upper: $0.upper) } }
    var selectionSummary: String { selectedEntity.map { "Selected \(ObjectNames.label($0))" } ?? selection?.description ?? "No selection" }
    var overlay: SelectionOverlay? {
        guard let selection = preview?.extent ?? selection else { return nil }
        return SelectionOverlay(selection: selection,preview: preview != nil,erase: preview?.clipboard == nil && preview?.state.isAir == true,
                                brush: preview?.actionLabel == "Paint stroke" || preview?.actionLabel == "Erase stroke",box: preview == nil ? selectedEntityBox : nil)
    }

    func refreshStatus() async {
        let presentation = await document.presentation()
        let state = presentation.status
        guard !operations.retired,state.revision >= documentRevision else { return }
        documentRevision = state.revision
        canUndo = state.canUndo; canRedo = state.canRedo; isDirty = state.isDirty
        history = presentation.history
        documentBounds = presentation.bounds
        search.documentChanged(revision: state.revision)
        projections.documentChanged(presentation.view)
        if let entity = selectedEntity,let point = try? EntityTree.block(entity.data) {
            let column = try? await document.column(point.column)
            guard documentRevision == state.revision,selectedEntity == entity else { return }
            let current = column?.entities.first { value in
                EntityIdentity(entity.data).map { EntityIdentity(value.data) == $0 } ?? (value == entity)
            }
            if let current {
                if current != entity { selectedEntity = current }
            } else {
                selectedEntity = nil; cornerA = nil; cornerB = nil
            }
        }
    }

    private func selectionChanged() {
        virtualStructure = nil
        projections.update(selectionRequest)
        updateSelectionInformation()
    }

    func setPlacement(blocks: Bool? = nil,creatures: Bool? = nil) {
        let blocks = blocks ?? placeBlocks,creatures = creatures ?? placeCreatures
        guard blocks || creatures,!busy else { return }
        placeBlocks = blocks; placeCreatures = creatures
        if var current = preview,current.isPlacement {
            current.blocks = blocks; current.creatures = creatures; preview = current
        }
    }

    func assignSelection(a: BlockPosition?,b: BlockPosition?,entity: WorldEntity? = nil) {
        selectedEntity = entity; cornerA = a; cornerB = b
    }

    func resetBlockInspection() {
        showsInventory = false
        inspection = nil; inspectedState = ""; inspectedObject = false; objectNBT = ""
    }

    func propose(erase: Bool,replace: Bool = false) {
        guard selectedEntity == nil else { message = "Select blocks to fill, replace or erase; entity data is in Tools → Objects"; return }
        guard !busy, let selection else { return }
        do {
            try selection.validateEdit()
            picking?.cancel(); pickRevision += 1
            let chosen = blockIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            let state = erase ? BlockFill.air : chosen.isEmpty ? Self.materials[materialIndex].1 : try BlockCatalog.resolve(chosen)
            if !erase {
                recentMaterials = Array(([state.identifier]+recentMaterials.filter { $0 != state.identifier }).prefix(12))
                preferences.recentMaterials = recentMaterials
            }
            preview = try FillPreview(selection: selection,state: state,matching: replace ? Self.materials[replaceIndex].1 : nil,shape: shape,cells: selectedCells,
                predicate: BlockPredicate.parse(filterExpression),pattern: erase ? nil : BlockPattern.parse(mixture,seed: UInt64(bitPattern: Int64(mixtureSeed)),gradient: BlockAxis(rawValue: gradient)),thickness: thickness)
            message = "\(preview!.label) \(selection.volume.formatted()) blocks · Apply to accept, Cancel to keep the world"
        } catch { fail(error) }
    }

    func apply() {
        guard let preview, !busy,!strokeActive,!stampReading,preview.placementOrigins?.isEmpty != true else { return }
        stopStamping()
        freezePlacement()
        if preview.growStructure { perform { document,id in try await document.growStructure(to: preview.selection,id: id) }; return }
        if preview.createColumns { perform { document,id in try await document.createColumns(preview.selection,id: id) }; return }
        if let file = preview.recoveredFile {
            let files = files
            perform { document,id in
                guard let recovery = preview.recovered else { throw WorldError.invalid("Reopen Recover before applying these edits") }
                let change = try await document.recover(recovery,id: id)
                let archived = (try? await files.run { try PreservedDrafts.markRecovered(file); return true }) ?? false
                if !archived { return DocumentChange(view: change.view,affected: change.affected,changedBlocks: change.changedBlocks,label: "Recovered; preserved draft could not be archived") }
                return change
            }
            return
        }
        var retained = keepPlacing && preview.clipboard != nil && preview.moveSource == nil ? preview : nil
        if retained?.placementOrigins != nil { retained?.placementOrigins = [] }
        perform(retaining: retained) { document,id in try await document.edit(preview.edits,label: preview.label,id: id) }
    }
    func undo() { perform { document,id in try await document.undo(id: id) } }
    func redo() { perform { document,id in try await document.redo(id: id) } }
    func restoreHistory(to index: Int) { perform { document,id in try await document.travel(to: index,id: id) } }

    func cancel() {
        if strokeActive { cancelStroke() }
        else if preparing {
            operations.cancelPreparation()
            message = "Cancelling…"
        } else if let operation {
            Task {
                let cancelled = await operations.cancel(operation)
                if self.operation == operation { message = cancelled ? "Cancelling…" : "Accepting the change; Undo will reverse it" }
            }
        } else if busy { message = "Finishing the file operation…" }
        else { stopStamping(); freezePlacement(); preview = nil; picking?.cancel(); pickRevision += 1; message = "Preview cancelled" }
    }

    func copy(move: Bool = false,take: Bool = false,place: Bool = false,stamping: Bool = false) {
        if let virtualStructure {
            retainClipboard(virtualStructure.value)
            if place { paste(stamping: stamping,followCursor: true) }
            message = "Virtual structure copied · choose a destination, then Paste or Stamp"
            return
        }
        guard !busy, let selection,let request = selectionRequest else { return }
        clipboardTicket += 1; let ticket = clipboardTicket, shape = shape, cells = selectedCells, thickness = thickness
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
            self.clipboardAnchor = BlockPosition(x: 0,y: 0,z: 0)
            self.preview = nil
            self.followsCursor = take || move || place
            if move {
                self.preview = FillPreview(selection: selection,state: BlockFill.air,clipboard: value,moveSource: selection,
                    sourceCells: sourceCells,sourceEntity: request.entity,blocks: request.entity == nil && self.placeBlocks,creatures: self.placeCreatures)
            }
            if place { try self.preparePlacement(stamping: stamping,followCursor: true) }
            if !place { self.message = move ? "Move the preview, click to fix its position, then Apply" : request.entity == nil ? "Copied blocks, block entities and creatures" : "Copied the selected entity" }
        }
    }

    func paste(stamping: Bool = false,followCursor: Bool = false) {
        guard !busy,clipboard != nil,cornerA != nil || virtualStructure != nil else { return }
        do { try preparePlacement(stamping: stamping,followCursor: followCursor) }
        catch { fail(error) }
    }

    private func preparePlacement(stamping: Bool,followCursor: Bool) throws {
        guard let clipboard else { return }
        let point = cornerA ?? virtualStructure?.origin ?? BlockPosition(x: 0,y: 0,z: 0)
        let origin = BlockPosition(x: point.x-clipboardAnchor.x,y: point.y-clipboardAnchor.y,z: point.z-clipboardAnchor.z)
        let selection = clipboard.selection(at: origin)
        try selection.validateEdit()
        preview = try FillPreview(selection: selection,state: BlockFill.air,clipboard: clipboard,placementOrigins: stamping ? [] : nil,
            predicate: BlockPredicate.parse(filterExpression),includeAir: includeAir,repeatCount: repeatCount,step: SIMD3(stepX,stepY,stepZ),blocks: placeBlocks,creatures: placeCreatures)
        followsCursor = followCursor
        pointerTool = .select
        stampSpacing = max(1,max(clipboard.size.x,clipboard.size.z))
        message = stamping ? "Click or drag to stamp copies, then Apply the whole batch" : "Move the preview, click to fix its position, then Apply"
    }

    func movePreview(to point: BlockPosition) {
        guard !busy, let current = preview,let clipboard = current.clipboard else { return }
        let selection = clipboard.selection(at: point)
        do {
            try selection.validateEdit()
            var moved = current; moved.selection = selection; preview = moved
        } catch { fail(error) }
    }

    func transform(mirror: Bool) {
        guard !busy,let value = preview?.clipboard ?? clipboard else { return }
        let transform = BlockTransform(axis: transformAxis,mirror: mirror),allowed = allowedStates,files = files
        let originalAnchor = clipboardAnchor
        prepareAction("Transform") { _,_ in
            try await files.run { try value.transformed(transform,allowed: allowed) }
        } receive: { result in
            let anchor = transform.point(originalAnchor,size: value.size)
            if var current = self.preview,current.clipboard != nil {
                let point = current.selection.lower
                let origin = BlockPosition(x: point.x+originalAnchor.x-anchor.x,y: point.y+originalAnchor.y-anchor.y,z: point.z+originalAnchor.z-anchor.z)
                let destination = result.selection(at: origin)
                try destination.validateEdit()
                current.clipboard = result
                current.selection = destination
                self.preview = current
            }
            self.clipboard = result
            if let virtual = self.virtualStructure { self.showVirtual(result,name: virtual.name,origin: virtual.origin) }
            self.clipboardAnchor = anchor
            self.message = "Clipboard transformed · Apply to accept the placement"
        }
    }

    func selectConnected(planar: Bool) {
        guard !busy,let selection,let start = cornerA else { return }
        let plane = planar ? transformAxis : nil,files = files
        prepareAction("Select connected") { document,id in
            let value = try await document.copy(selection,id: id)
            return try await files.run { try value.connected(from: start,in: selection,plane: plane) }
        } receive: { cells in
            self.selectedCells = cells
            self.preview = nil
            self.message = "Selected \(cells.count.formatted()) connected blocks inside the box"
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
        guard let state = value.state(BlockPosition(x: 0,y: 0,z: 0)),!state.isOmitted else { throw WorldError.invalid("This cell is omitted from the structure") }
        return state
    }

    private func adoptMaterial(_ state: BlockState) {
        blockIdentifier = state.identifier
        message = "Material: \(state.identifier)"
    }

    func inspectBlock() {
        guard !busy,let p = cornerA else { return }
        let files = files
        prepareAction("Inspect block") { document,_ in
            let revision = await document.status().revision
            guard let column = try await document.column(p.column) else { throw WorldError.invalid("Selected column is unavailable") }
            let state = column.sections[p.section]?.state(p.x & 15,p.y & 15,p.z & 15) ?? BlockFill.air
            guard !state.isOmitted else { throw WorldError.invalid("This cell is omitted from the structure") }
            let object = column.blockEntities.first { $0.position == p }
            let encoded = try await files.run { try object.map { try SNBT.encode($0.data) } ?? "" }
            guard await document.status().revision == revision else { throw CancellationError() }
            return (state: state.identifier,nbt: encoded,hasObject: object != nil,version: column.dataVersion,revision: revision)
        } receive: { result in
            self.inspectedState = result.state; self.objectNBT = result.nbt; self.inspectedObject = result.hasObject
            self.inspectedDataVersion = result.version
            self.inspection = (p,result.revision)
            self.message = result.hasObject ? "Edit the typed NBT, then choose Preview NBT" : "This block has no block-entity NBT"
        }
    }

    func proposeNBT(remove: Bool = false) {
        guard !busy,let inspected = inspection,inspectedObject else { return }
        let text = objectNBT,files = files
        prepareAction("Preview NBT") { document,id in
            guard await document.status().revision == inspected.revision else { throw WorldError.invalid("The document changed; inspect the block again before editing NBT") }
            let region = BlockSelection(inspected.point,inspected.point)
            let value = try await document.copy(region,id: id)
            guard let original = value.objects.first else { throw WorldError.invalid("The block entity is no longer present") }
            let result = try await files.run {
                var objects: [BlockEntity] = []
                if !remove {
                    let data = try SNBT.decode(text).preservingEmptyListTypes(from: original.data)
                    guard data["id"] == original.data["id"] else { throw WorldError.invalid("Keep the block-entity id unchanged; use a block operation to change its type") }
                    objects = [BlockEntity(position: original.position,data: data).moved(to: original.position)]
                }
                return BlockClipboard(dataVersion: value.dataVersion,size: value.size,palette: value.palette,indices: value.indices,objects: objects)
            }
            return FillPreview(selection: region,state: BlockFill.air,clipboard: result,actionLabel: remove ? "Clear NBT" : "Edit NBT")
        } receive: { proposal in
            self.acceptProposal(proposal)
        }
    }

    func nudge(_ axis: BlockAxis,amount: Int) {
        guard !busy else { return }
        let p = preview?.selection.lower ?? selection?.lower
        guard let p else { return }
        var delta = SIMD3<Int>.zero; delta[axis.index] = amount
        let target = BlockPosition(x: p.x+delta.x,y: p.y+delta.y,z: p.z+delta.z)
        if preview?.clipboard != nil { movePreview(to: target); return }
        guard let selection else { return }
        let high = BlockPosition(x: selection.upper.x+delta.x,y: selection.upper.y+delta.y,z: selection.upper.z+delta.z)
        do {
            try BlockSelection(target,high).validateEdit()
            setCorner(target,second: false); setCorner(high,second: true)
        } catch { fail(error) }
    }

    func importStructure() {
        guard !busy else { return }
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = false
        panel.allowedContentTypes = StructureFormat.extensions.compactMap { UTType(filenameExtension: $0) }
        panel.begin { [weak self] response in
            guard response == .OK,let file = panel.url,let self else { return }
            self.clipboardTicket += 1; let ticket = self.clipboardTicket
            self.fileAction("Reading structure…") {
                let value = try await self.files.run { try StructureFormat.read(file) }
                guard ticket == self.clipboardTicket else { return }
                self.showVirtual(value,name: file.deletingPathExtension().lastPathComponent)
                self.fileMessage = "Imported virtual structure · choose a destination and Paste"
            }
        }
    }

    func exportStructure() {
        guard !busy, let clipboard else { return }
        chooseStructureFile(virtualStructure?.name ?? "Clipboard",sparse: clipboard.indices.contains(BlockClipboard.omitted)) { file in
            try await self.files.run { try StructureFormat.write(clipboard,to: file) }
            self.fileMessage = "Clipboard exported as \(file.lastPathComponent)"
        }
    }

    func exportSelection() {
        if virtualStructure != nil { exportStructure(); return }
        guard !busy,let request = selectionRequest else { return }
        Task {
            await selectionInfoTask?.value
            guard selectionRequest == request else { return }
        chooseStructureFile(selectionFileName,sparse: request.shape != .box || request.cells != nil) { file in
            let capture = try await self.document.readSelection(request)
            try await self.files.run { try StructureFormat.write(capture.value,to: file) }
            self.fileMessage = "Selection exported as \(file.lastPathComponent)"
        }
        }
    }

    private func chooseStructureFile(_ name: String,sparse: Bool,write: @escaping @MainActor (URL) async throws -> Void) {
        FormatSavePanel.begin(name: name,formats: SaveFormat.structures,memory: .structure,preferences: preferences,preferred: sparse ? "nbt" : nil,
                              message: sparse ? "This shape leaves gaps; .nbt, .snbt and .mcstructure keep them as untouched space." : "Blocks, block entities and creatures are saved.") { [weak self] file in
            self?.fileAction("Writing structure…") { try await write(file) }
        }
    }

    func recoverPreserved(_ item: PreservedDraft,choice: RecoveryChoice = .requireAgreement) {
        guard !busy else { return }
        fileAction("Reading preserved edits…") {
            let archive = try await self.files.run { try PreservedDrafts.load(item.file) }
            let recovery = try await self.document.recoveryPlan(from: archive,choice: choice)
            self.acceptProposal(FillPreview(selection: recovery.selection,state: BlockFill.air,recovered: recovery,recoveredFile: item.file,actionLabel: "Recover preserved edits"))
            let conflict = recovery.conflicts.total == 0 ? "No conflicts." : "\(recovery.conflicts.blocks) block conflicts, \(recovery.conflicts.creatures) creature conflicts · \(choice.rawValue)."
            let growth = recovery.growth.map { " \($0.created.count) new chunks\($0.extent == nil ? "" : " and expanded structure bounds")." } ?? ""
            self.reportFile("Edits kept \(item.date.formatted(date: .abbreviated,time: .shortened)) are ready. \(conflict)\(growth) Apply rechecks changed values; Undo reverses the whole recovery.")
        }
    }

    func selectDocument() {
        guard !busy,let bounds = documentBounds else { return }
        setCorner(bounds.lower,second: false)
        setCorner(bounds.upper,second: true)
        message = "Selected the whole structure"
    }

    func retainClipboard(_ value: BlockClipboard?) { clipboard = value; clipboardAnchor = BlockPosition(x: 0,y: 0,z: 0) }

    func save() {
        fileAction("Saving…") { try await self.saveAccepted() }
    }

    func saveAccepted() async throws {
        try await saveAccepted(refreshView: true)
    }

    func saveAccepted(refreshView: Bool) async throws {
        let progress = LoadingProgress(name: "Save",step: LoadingStep(title: "Preparing save"))
        saveProgress = progress
        do {
            let change = try await document.save { progress.update($0) }
            if case .structure(let source) = await document.persistence { structure = source }
            await refreshStatus()
            fileMessage = isDirty ? "Saved; newer changes are still unsaved" : change.label
            if progress.finish(.completed) { issues?.loading(progress) }
            if refreshView {
                let changed = changed
                Task { await changed(change) }
            }
        } catch {
            if progress.finish(.failed) { issues?.loading(progress) }
            throw error
        }
    }

    func saveCopy() {
        guard !busy else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = structure.map { "Edited-"+$0.file.lastPathComponent } ?? "Edited world"
        panel.message = structure == nil ? "Save the accepted edits as a new Minecraft world folder." : "Save the edited structure as a new file, preserving its format and metadata."
        panel.begin { [weak self] response in
            guard response == .OK,let destination = panel.url,let self else { return }
            self.fileAction("Saving a Minecraft world copy…") {
                if let structure = self.structure {
                    let extent = await self.document.bounds ?? structure.bounds
                    let value = try await self.document.readSelection(extent)
                    try await self.files.run { try structure.saveCopy(value,to: destination,extent: extent) }
                    self.fileMessage = "Structure saved as \(destination.lastPathComponent)"
                } else {
                    let state = try await self.document.exportState()
                    try await self.files.run { try WorldExport.saveCopy(world: state.world,to: destination,view: state.view,sources: state.sources) }
                    self.fileMessage = "World copy saved · revision \(state.view.revision)"
                }
            }
        }
    }

    func fail(_ error: Error,_ context: String? = nil) {
        let text = context.map { "\($0): \(error.localizedDescription)" } ?? error.localizedDescription
        message = text; issues?.report(text)
    }

    func fileAction(_ text: String,work: @escaping @MainActor () async throws -> Void) {
        guard !busy,!fileBusy else { return }
        fileMessage = text
        let started = Date()
        operations.startFile(work: work) { [self] error in
            if let error {
                if error is CancellationError { fileMessage = "File operation cancelled"; issues?.action(text,status: "Cancelled",started: started) }
                else {
                    fileMessage = error.localizedDescription
                    issues?.report("\(text.replacingOccurrences(of: "…",with: "")) failed: \(fileMessage)")
                    issues?.action(text,status: "Failed",started: started,details: ["error": fileMessage])
                }
            } else { issues?.action(text,status: "Done",started: started) }
        }
    }

    func perform(retaining retained: FillPreview? = nil,_ work: @escaping @Sendable (WorldDocument,UUID) async throws -> DocumentChange) {
        guard !busy else { return }
        picking?.cancel(); pickRevision += 1
        message = "Reading the required blocks…"
        let label = preview?.label ?? "Edit",started = Date(),region = selection.map { "\($0.lower.x),\($0.lower.y),\($0.lower.z):\($0.upper.x),\($0.upper.y),\($0.upper.z)" } ?? ""
        operations.start(kind: .change,work: work) { [self] result in
            switch result {
            case .success(let change):
                preview = retained
                if retained != nil { followsCursor = true }
                await refreshStatus()
                message = "\(change.label) · \(change.changedBlocks.formatted()) blocks · \(isDirty ? "Unsaved changes" : "No unsaved changes")"
                issues?.action(change.label,status: "Done",started: started,details: ["blocks": String(change.changedBlocks),"revision": String(change.revision),"selection": region])
                await changed(change)
            case .failure(let error):
                if error is CancellationError {
                    message = "Cancelled; no blocks changed"
                    issues?.action(label,status: "Cancelled",started: started)
                } else {
                    fail(error)
                    issues?.action(label,status: "Failed",started: started,details: ["error": error.localizedDescription,"selection": region])
                }
                await refreshStatus()
            }
        }
    }

    func finish(persistSelection: Bool = true) async {
        cancelStroke()
        freezePlacement()
        picking?.cancel(); pickRevision += 1
        if persistSelection { await settleCurrentAction() }
        else { await settleAcceptedChanges() }
        search.cancel()
        projections.cancel()
        previewTask?.cancel(); previewTicket += 1
        if persistSelection { await showPreview(nil,previewTicket) }
        else {
            let showPreview = showPreview,ticket = previewTicket
            Task { await showPreview(nil,ticket) }
        }
        guard persistSelection else { return }
        do { try await document.persistSelection(selection) }
        catch { fileMessage = "Selection recovery was not saved: \(error.localizedDescription)" }
    }

    func waitForAction() async { await operations.waitForAction() }

    var requiresExitSettlement: Bool {
        operations.accepting || saveProgress?.snapshot.outcome == nil && saveProgress != nil
    }

    func cancelBackgroundWork() {
        stopStamping(); freezePlacement()
        selectionInfoTask?.cancel()
        picking?.cancel(); pickRevision += 1
        search.cancel()
        projections.cancel()
        previewTask?.cancel(); previewTicket += 1
        operations.cancelPreparation()
    }

    func settleAcceptedChanges() async {
        await operations.settleAcceptedChanges(waitForSave: saveProgress != nil && saveProgress?.snapshot.outcome == nil)
    }

    func settleCurrentAction() async {
        await operations.settle()
    }

    func retire() { operations.retire(); cancelBackgroundWork() }

    func acceptProposal(_ proposal: FillPreview) {
        preview = proposal
        message = "\(proposal.label) · Apply to accept, Cancel to keep the original"
    }

    func reportFile(_ text: String) { fileMessage = text }

    func prepareClipboard(_ label: String,region: BlockSelection? = nil,work: @escaping @Sendable (BlockClipboard) throws -> FillPreview,receive: (@MainActor (FillPreview) -> Void)? = nil) {
        guard !busy,let area = region ?? selection else { return }
        let files = files
        prepareAction(label) { document,id in
            let value = try await document.copy(area,id: id)
            return try await files.run { try work(value) }
        } receive: { proposal in
            if let receive { receive(proposal) } else { self.acceptProposal(proposal) }
        }
    }

    private func prepareAction<Value: Sendable>(_ label: String,work: @escaping @Sendable (WorldDocument,UUID) async throws -> Value,receive: @escaping @MainActor (Value) throws -> Void) {
        guard !busy else { return }
        picking?.cancel(); pickRevision += 1
        message = "\(label)…"
        operations.start(kind: .preparation,work: work) { [self] result in
            do { try receive(result.get()) }
            catch is CancellationError { message = "\(label) cancelled" }
            catch { fail(error,label) }
        }
    }
}
