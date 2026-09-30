import Foundation
import Combine
import AppKit
import UniformTypeIdentifiers

struct FillPreview: Sendable {
    var selection: BlockSelection
    var state: BlockState
    var matching: BlockState? = nil
    var shape: SelectionShape = .box
    var clipboard: BlockClipboard? = nil
    var moveSource: BlockSelection? = nil
    var cells: Set<BlockPosition>? = nil
    var sourceCells: Set<BlockPosition>? = nil
    var predicate: BlockPredicate = .any
    var pattern: BlockPattern? = nil
    var includeAir = true
    var repeatCount = 1
    var step = SIMD3<Int>.zero
    var replaceEntities = false
    var createColumns = false
    var growStructure = false
    var recovered: [RegionEdit]? = nil
    var recoveredFile: URL? = nil
    var blocks = true
    var creatures = true
    var thickness = 1
    var isPlacement: Bool { clipboard != nil && actionLabel == nil && recovered == nil }
    var edits: [RegionEdit] {
        if createColumns || growStructure { return [] }
        if let recovered { return recovered }
        var result: [RegionEdit] = []
        if let moveSource { result.append(RegionEdit(selection: moveSource,state: BlockFill.air,cells: sourceCells,removeEntities: creatures,changesBlocks: blocks)) }
        let placed = creatures ? clipboard : clipboard?.withoutEntities
        for i in 0..<repeatCount {
            let offset = step &* SIMD3(repeating: i),p = selection.lower
            let target = clipboard?.selection(at: BlockPosition(x: p.x+offset.x,y: p.y+offset.y,z: p.z+offset.z)) ?? selection
            result.append(RegionEdit(selection: target,state: state,matching: matching,shape: shape,clipboard: placed,
                predicate: predicate,pattern: pattern,includeAir: includeAir,cells: cells,removeEntities: replaceEntities,preserveEntityIDs: replaceEntities || moveSource != nil && i == 0,
                changesBlocks: blocks,thickness: thickness))
        }
        return result
    }
    var extent: BlockSelection {
        let offset = step &* SIMD3(repeating: max(0,repeatCount-1)),a = selection.lower,b = selection.upper
        return BlockSelection(BlockPosition(x: min(a.x,a.x+offset.x),y: min(a.y,a.y+offset.y),z: min(a.z,a.z+offset.z)),
            BlockPosition(x: max(b.x,b.x+offset.x),y: max(b.y,b.y+offset.y),z: max(b.z,b.z+offset.z)))
    }
    var actionLabel: String? = nil
    var label: String { actionLabel ?? (moveSource != nil ? "Move" : repeatCount > 1 ? "Repeat" : clipboard != nil ? "Paste" : matching != nil ? "Replace" : state.isAir ? "Erase" : "Fill") }
}

@MainActor final class EditingSession: ObservableObject {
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
    @Published var preview: FillPreview? { didSet { updatePreviewGeometry() } }
    @Published var previewDetail = ""
    var previewTask: Task<Void,Never>?
    var previewTicket: UInt64 = 0
    let previewPool = WorkPool(name: "Selection preview",count: 1)
    let showPreview: @Sendable (PreviewGeometry?,UInt64) async -> Void
    @Published private(set) var busy = false
    @Published private(set) var fileBusy = false
    @Published private(set) var fileMessage = ""
    @Published var blockIdentifier = ""
    @Published var recentMaterials: [String] = UserDefaults.standard.stringArray(forKey: "recentMaterials") ?? []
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
    @Published var showsCreatures = false
    var entityInspection: (selection: BlockSelection,revision: UInt64)?
    @Published private(set) var inspectedState = ""
    @Published private(set) var inspectedObject = false
    private var inspection: (point: BlockPosition,revision: UInt64)?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var history = DocumentHistory()
    private(set) var documentBounds: BlockSelection?
    @Published var message = "Click two blocks to select · Shift-click to start again"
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
    let files = WorkPool(name: "Editor files",count: 1)
    @Published var pickingSecond = false
    let document: WorldDocument
    let search: ObjectSearchSession
    let projections: ProjectionSession
    private let changed: @Sendable (DocumentChange) async -> Void
    private var picking: Task<Void,Never>?
    private var pickRevision = 0
    private var action: Task<Void,Never>?
    private var fileTask: Task<Void,Never>?
    private var clipboardTicket = 0
    private var operation: UUID?

    init(document: WorldDocument,structure: StructureSource? = nil,allowedStates: [String: [String: Set<String>]] = [:],showPreview: @escaping @Sendable (PreviewGeometry?,UInt64) async -> Void = { _,_ in },changed: @escaping @Sendable (DocumentChange) async -> Void) {
        self.document = document; self.changed = changed; self.structure = structure; self.allowedStates = allowedStates; self.showPreview = showPreview
        search = ObjectSearchSession(document: document)
        projections = ProjectionSession(document: document)
    }
    var canCancel: Bool { !busy || operation != nil }
    var selection: BlockSelection? { cornerA.map { BlockSelection($0,cornerB ?? $0) } }
    var overlay: SelectionOverlay? {
        guard let selection = preview?.extent ?? selection else { return nil }
        return SelectionOverlay(selection: selection,preview: preview != nil,erase: preview?.clipboard == nil && preview?.state.isAir == true)
    }

    func refreshStatus() async {
        let state = await document.status()
        canUndo = state.canUndo; canRedo = state.canRedo; isDirty = state.isDirty
        history = await document.history()
        documentBounds = await document.bounds
        search.documentChanged(revision: state.revision)
        projections.documentChanged(revision: state.revision)
    }

    private func selectionChanged() {
        projections.update(selection.map { ProjectionSession.Request(selection: $0,shape: shape,cells: selectedCells,thickness: thickness) })
    }

    func setPlacement(blocks: Bool? = nil,creatures: Bool? = nil) {
        let blocks = blocks ?? placeBlocks,creatures = creatures ?? placeCreatures
        guard blocks || creatures,!busy else { return }
        placeBlocks = blocks; placeCreatures = creatures
        if var current = preview,current.isPlacement {
            current.blocks = blocks; current.creatures = creatures; preview = current
        }
    }

    func selectCreature(at point: BlockPosition) {
        guard !busy else { return }
        choose(point,restart: true); choose(point,restart: false)
        showsCreatures = true
        inspectEntities()
    }

    func setCorner(_ point: BlockPosition,second: Bool) {
        guard !busy else { return }
        guard abs(point.x) <= 30_000_000,abs(point.z) <= 30_000_000,(-2048..<2048).contains(point.y) else {
            message = "Selection coordinates exceed the supported world range"; return
        }
        picking?.cancel(); pickRevision += 1; preview = nil; selectedCells = nil; inspection = nil; inspectedState = ""; inspectedObject = false; objectNBT = ""
        if second { cornerB = point } else { cornerA = point; if !pickingSecond { cornerB = nil } }
        pickingSecond = true
        message = "Selection stays in world coordinates while you fly"
    }

    func pick(_ ray: BlockRay,restart: Bool) {
        guard !busy else { return }
        picking?.cancel(); pickRevision += 1
        let ticket = pickRevision, document = document
        let second = !restart && cornerA != nil && pickingSecond
        message = "Reading the selected block…"
        picking = Task {
            do {
                let target = try await ray.target { try await document.column($0) }
                guard ticket == pickRevision, !Task.isCancelled else { return }
                switch target {
                case .block(let hit): choose(hit.position,second: second,restart: restart)
                case .entity(let entity):
                    selectCreature(at: BlockPosition(x: Int(floor(entity.position.x)),y: Int(floor(entity.position.y)),z: Int(floor(entity.position.z))))
                    message = "Selected \(ObjectNames.label(entity)) · its data is under Creatures and inventories"
                case nil: message = "No block within 512 blocks; move closer"
                }
            } catch is CancellationError {
            } catch { if ticket == pickRevision { fail(error) } }
        }
    }

    func choose(_ point: BlockPosition,restart: Bool) {
        choose(point,second: !restart && cornerA != nil && pickingSecond,restart: restart)
    }

    private func choose(_ point: BlockPosition,second: Bool,restart: Bool) {
        if restart { cornerB = nil; pickingSecond = false }
        setCorner(point,second: second)
    }

    func clear() {
        guard !busy else { return }
        picking?.cancel(); pickRevision += 1
        cornerA = nil; cornerB = nil; preview = nil; selectedCells = nil; pickingSecond = false; inspection = nil; inspectedState = ""; inspectedObject = false; objectNBT = ""
        message = "Click two blocks to select · Shift-click to start again"
    }

    func propose(erase: Bool,replace: Bool = false) {
        guard !busy, let selection else { return }
        do {
            try selection.validateEdit()
            picking?.cancel(); pickRevision += 1
            let chosen = blockIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            let state = erase ? BlockFill.air : chosen.isEmpty ? Self.materials[materialIndex].1 : try BlockCatalog.resolve(chosen)
            if !erase {
                recentMaterials = Array(([state.identifier]+recentMaterials.filter { $0 != state.identifier }).prefix(12))
                UserDefaults.standard.set(recentMaterials,forKey: "recentMaterials")
            }
            preview = try FillPreview(selection: selection,state: state,matching: replace ? Self.materials[replaceIndex].1 : nil,shape: shape,cells: selectedCells,
                predicate: BlockPredicate.parse(filterExpression),pattern: erase ? nil : BlockPattern.parse(mixture,seed: UInt64(bitPattern: Int64(mixtureSeed)),gradient: BlockAxis(rawValue: gradient)),thickness: thickness)
            message = "\(preview!.label) \(selection.volume.formatted()) blocks · Apply to accept, Cancel to keep the world"
        } catch { fail(error) }
    }

    func apply() {
        guard let preview, !busy,!strokeActive else { return }
        freezePlacement()
        if preview.growStructure { perform { document,id in try await document.growStructure(to: preview.selection,id: id) }; return }
        if preview.createColumns { perform { document,id in try await document.createColumns(preview.selection,id: id) }; return }
        if let file = preview.recoveredFile {
            perform { document,id in
                let change = try await document.edit(preview.edits,label: preview.label,id: id)
                try? PreservedDrafts.markRecovered(file)
                return change
            }
            return
        }
        let retained = keepPlacing && preview.clipboard != nil && preview.moveSource == nil ? preview : nil
        perform(retaining: retained) { document,id in try await document.edit(preview.edits,label: preview.label,id: id) }
    }
    func undo() { perform { document,id in try await document.undo(id: id) } }
    func redo() { perform { document,id in try await document.redo(id: id) } }
    func restoreHistory(to index: Int) { perform { document,id in try await document.travel(to: index,id: id) } }

    func cancel() {
        if strokeActive { cancelStroke() }
        else if let operation {
            Task {
                let cancelled = await document.cancel(operation)
                if self.operation == operation { message = cancelled ? "Cancelling…" : "Accepting the change; Undo will reverse it" }
            }
        } else if busy { message = "Finishing the file operation…" }
        else { freezePlacement(); preview = nil; picking?.cancel(); pickRevision += 1; message = "Preview cancelled" }
    }

    func copy(move: Bool = false,take: Bool = false) {
        guard !busy, let selection else { return }
        picking?.cancel(); pickRevision += 1
        busy = true; let id = UUID(); operation = id; message = "Reading selected blocks…"
        clipboardTicket += 1; let ticket = clipboardTicket, shape = shape, cells = selectedCells, thickness = thickness
        action = Task {
            defer { busy = false; operation = nil }
            do {
                let raw = try await document.copy(selection,id: id)
                let (value,sourceCells) = try await files.run {
                    let value = try raw.filtered(in: selection,shape: shape,cells: cells,thickness: thickness)
                    return (value,move ? value.positions(at: selection.lower) : nil)
                }
                guard ticket == clipboardTicket else { return }
                clipboard = value; clipboardAnchor = BlockPosition(x: 0,y: 0,z: 0); preview = nil
                followsCursor = take
                if move { preview = FillPreview(selection: selection,state: BlockFill.air,clipboard: value,moveSource: selection,sourceCells: sourceCells,blocks: placeBlocks,creatures: placeCreatures) }
                message = move ? "Set the destination coordinates, then Apply" : "Copied blocks, block entities and creatures"
            } catch is CancellationError { message = "Copy cancelled" }
            catch { fail(error) }
        }
    }

    func paste() {
        guard !busy,let clipboard,let point = cornerA else { return }
        let origin = BlockPosition(x: point.x-clipboardAnchor.x,y: point.y-clipboardAnchor.y,z: point.z-clipboardAnchor.z)
        let selection = clipboard.selection(at: origin)
        do {
            try selection.validateEdit()
            preview = try FillPreview(selection: selection,state: BlockFill.air,clipboard: clipboard,
                predicate: BlockPredicate.parse(filterExpression),includeAir: includeAir,repeatCount: repeatCount,step: SIMD3(stepX,stepY,stepZ),blocks: placeBlocks,creatures: placeCreatures)
            message = "Set the destination coordinates, then Apply"
        } catch { fail(error) }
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
        let transform = BlockTransform(axis: transformAxis,mirror: mirror),allowed = allowedStates
        busy = true; operation = nil
        action = Task {
            defer { busy = false }
            do {
                let result = try await files.run { try value.transformed(transform,allowed: allowed) }
                let anchor = transform.point(clipboardAnchor,size: value.size)
                if var current = preview,current.clipboard != nil {
                    let point = current.selection.lower
                    let origin = BlockPosition(x: point.x+clipboardAnchor.x-anchor.x,y: point.y+clipboardAnchor.y-anchor.y,z: point.z+clipboardAnchor.z-anchor.z)
                    let destination = result.selection(at: origin)
                    try destination.validateEdit()
                    current.clipboard = result; current.selection = destination; preview = current
                }
                clipboardAnchor = anchor
                clipboard = result
                message = "Clipboard transformed · Apply to accept the placement"
            } catch { fail(error) }
        }
    }

    func selectConnected(planar: Bool) {
        guard !busy,let selection,let start = cornerA else { return }
        let plane = planar ? transformAxis : nil
        busy = true; let id = UUID(); operation = id
        action = Task {
            defer { busy = false; operation = nil }
            do {
                let value = try await document.copy(selection,id: id)
                let cells = try await files.run { try value.connected(from: start,in: selection,plane: plane) }
                selectedCells = cells; preview = nil
                message = "Selected \(cells.count.formatted()) connected blocks inside the box"
            } catch { fail(error) }
        }
    }

    func sampleBlock() {
        guard !busy,let p = cornerA else { return }
        busy = true
        action = Task {
            defer { busy = false }
            do { try await adoptMaterial(at: p) } catch { fail(error) }
        }
    }

    func pickMaterial(_ ray: BlockRay) {
        guard !busy else { return }
        let document = document
        Task {
            do {
                guard let point = try await ray.pick(read: { try await document.column($0) }) else { message = "No block within 512 blocks; move closer"; return }
                try await adoptMaterial(at: point)
            } catch { fail(error) }
        }
    }

    private func adoptMaterial(at p: BlockPosition) async throws {
        guard let column = try await document.column(p.column) else { throw WorldError.invalid("Selected column is unavailable") }
        let state = column.sections[p.section]?.state(p.x & 15,p.y & 15,p.z & 15) ?? BlockFill.air
        guard !state.isOmitted else { throw WorldError.invalid("This cell is omitted from the structure") }
        blockIdentifier = state.identifier
        message = "Material: \(state.identifier)"
    }

    func inspectBlock() {
        guard !busy,let p = cornerA else { return }
        busy = true
        action = Task {
            defer { busy = false }
            do {
                let revision = await document.status().revision
                guard let column = try await document.column(p.column) else { throw WorldError.invalid("Selected column is unavailable") }
                let state = column.sections[p.section]?.state(p.x & 15,p.y & 15,p.z & 15) ?? BlockFill.air
                guard !state.isOmitted else { throw WorldError.invalid("This cell is omitted from the structure") }
                let object = column.blockEntities.first { $0.position == p }
                let encoded = try await files.run { try object.map { try SNBT.encode($0.data) } ?? "" }
                inspectedState = state.identifier; objectNBT = encoded; inspectedObject = object != nil
                inspectedDataVersion = column.dataVersion
                inspection = (p,revision)
                message = object == nil ? "This block has no block-entity NBT" : "Edit the typed NBT, then choose Preview NBT"
            } catch { fail(error) }
        }
    }

    func proposeNBT(remove: Bool = false) {
        guard !busy,let inspected = inspection,inspectedObject else { return }
        let text = objectNBT
        busy = true
        action = Task {
            defer { busy = false }
            do {
                guard await document.status().revision == inspected.revision else { throw WorldError.invalid("The document changed; inspect the block again before editing NBT") }
                let region = BlockSelection(inspected.point,inspected.point)
                let value = try await document.copy(region,id: UUID())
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
                preview = FillPreview(selection: region,state: BlockFill.air,clipboard: result,actionLabel: remove ? "Clear NBT" : "Edit NBT")
                message = "\(preview!.label) · Apply to accept, Cancel to keep the original"
            } catch { fail(error) }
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
                self.clipboard = value; self.clipboardAnchor = BlockPosition(x: 0,y: 0,z: 0)
                self.fileMessage = "Structure imported; select a destination and choose Paste"
            }
        }
    }

    func exportStructure() {
        guard !busy, let clipboard else { return }
        chooseStructureFile("Clipboard",sparse: clipboard.indices.contains(BlockClipboard.omitted)) { file in
            try await self.files.run { try StructureFormat.write(clipboard,to: file) }
            self.fileMessage = "Clipboard exported as \(file.lastPathComponent)"
        }
    }

    func exportSelection() {
        guard !busy,let selection else { return }
        let shape = shape,cells = selectedCells,thickness = thickness
        chooseStructureFile("Selection",sparse: shape != .box || cells != nil) { file in
            let raw = try await self.document.copy(selection,id: UUID())
            try await self.files.run { try StructureFormat.write(raw.filtered(in: selection,shape: shape,cells: cells,thickness: thickness),to: file) }
            self.fileMessage = "Selection exported as \(file.lastPathComponent)"
        }
    }

    private func chooseStructureFile(_ name: String,sparse: Bool,write: @escaping @MainActor (URL) async throws -> Void) {
        FormatSavePanel.begin(name: name,formats: SaveFormat.structures,memory: "structureFormat",preferred: sparse ? "nbt" : nil,
                              message: sparse ? "This shape leaves gaps; .nbt, .snbt and .mcstructure keep them as untouched space." : "Blocks, block entities and creatures are saved.") { [weak self] file in
            self?.fileAction("Writing structure…") { try await write(file) }
        }
    }

    func recoverPreserved(_ item: PreservedDraft) {
        guard !busy else { return }
        fileAction("Reading preserved edits…") {
            let archive = try await self.files.run { try PreservedDrafts.load(item.file) }
            let edits = try await self.document.recoveryEdits(from: archive)
            let low = edits.map(\.selection.lower),high = edits.map(\.selection.upper)
            let box = BlockSelection(BlockPosition(x: low.map(\.x).min()!,y: low.map(\.y).min()!,z: low.map(\.z).min()!),
                                     BlockPosition(x: high.map(\.x).max()!,y: high.map(\.y).max()!,z: high.map(\.z).max()!))
            self.acceptProposal(FillPreview(selection: box,state: BlockFill.air,recovered: edits,recoveredFile: item.file,actionLabel: "Recover preserved edits"))
            self.reportFile("Blocks edited on \(item.date.formatted(date: .abbreviated,time: .shortened)) go back over the current world in \(edits.count) chunks; other blocks keep their changes from Minecraft. Apply keeps them as one Undo action.")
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
        let change = try await document.save()
        if case .structure(let source) = await document.persistence { structure = source }
        await changed(change); await refreshStatus()
        fileMessage = isDirty ? "Saved; newer edits remain in the draft" : change.label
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
                    let value = try await self.document.copy(extent,id: UUID())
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
        fileBusy = true; fileMessage = text
        let started = Date()
        fileTask = Task {
            defer { fileBusy = false }
            do { try await work(); issues?.action(text,status: "Done",started: started) }
            catch is CancellationError { fileMessage = "File operation cancelled"; issues?.action(text,status: "Cancelled",started: started) }
            catch {
                fileMessage = error.localizedDescription
                issues?.report("\(text.replacingOccurrences(of: "…",with: "")) failed: \(fileMessage)")
                issues?.action(text,status: "Failed",started: started,details: ["error": fileMessage])
            }
        }
    }

    func perform(retaining retained: FillPreview? = nil,_ work: @escaping @Sendable (WorldDocument,UUID) async throws -> DocumentChange) {
        guard !busy else { return }
        picking?.cancel(); pickRevision += 1
        busy = true; let id = UUID(); operation = id
        message = "Reading the required blocks…"
        let label = preview?.label ?? "Edit",started = Date(),region = selection.map { "\($0.lower.x),\($0.lower.y),\($0.lower.z):\($0.upper.x),\($0.upper.y),\($0.upper.z)" } ?? ""
        action = Task {
            do {
                let result = try await work(document,id)
                await changed(result)
                preview = retained
                message = "\(result.label) · \(result.changedBlocks.formatted()) blocks · Draft saved"
                issues?.action(result.label,status: "Done",started: started,details: ["blocks": String(result.changedBlocks),"revision": String(result.revision),"selection": region])
            } catch is CancellationError {
                message = "Cancelled; no blocks changed"
                issues?.action(label,status: "Cancelled",started: started)
            } catch {
                fail(error)
                issues?.action(label,status: "Failed",started: started,details: ["error": error.localizedDescription,"selection": region])
            }
            operation = nil; busy = false
            await refreshStatus()
        }
    }

    func finish() async {
        cancelStroke()
        previewTask?.cancel(); previewTicket += 1
        await showPreview(nil,previewTicket)
        picking?.cancel()
        if let operation { _ = await document.cancel(operation) }
        await action?.value
        await fileTask?.value
        do { try await document.persistSelection(selection) }
        catch { fileMessage = "Selection recovery was not saved: \(error.localizedDescription)" }
    }

    func waitForAction() async { await action?.value }

    func acceptProposal(_ proposal: FillPreview) {
        preview = proposal
        message = "\(proposal.label) · Apply to accept, Cancel to keep the original"
    }

    func reportFile(_ text: String) { fileMessage = text }

    func prepareClipboard(_ label: String,region: BlockSelection? = nil,work: @escaping @Sendable (BlockClipboard) throws -> FillPreview,receive: (@MainActor (FillPreview) -> Void)? = nil) {
        guard !busy,let area = region ?? selection else { return }
        busy = true; let id = UUID(); operation = id
        action = Task {
            defer { busy = false; operation = nil }
            do {
                let value = try await document.copy(area,id: id)
                let proposal = try await files.run { try work(value) }
                if let receive { receive(proposal) } else { acceptProposal(proposal) }
            } catch { fail(error,label) }
        }
    }
}
