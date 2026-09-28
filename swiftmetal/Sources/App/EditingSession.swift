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
    var edits: [RegionEdit] {
        var result: [RegionEdit] = []
        if let moveSource { result.append(RegionEdit(selection: moveSource,state: BlockFill.air,cells: sourceCells)) }
        for i in 0..<repeatCount {
            let offset = step &* SIMD3(repeating: i),p = selection.lower
            let target = clipboard?.selection(at: BlockPosition(x: p.x+offset.x,y: p.y+offset.y,z: p.z+offset.z)) ?? selection
            result.append(RegionEdit(selection: target,state: state,matching: matching,shape: shape,clipboard: clipboard,
                predicate: predicate,pattern: pattern,includeAir: includeAir,cells: cells))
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
    @Published private(set) var cornerA: BlockPosition?
    @Published private(set) var cornerB: BlockPosition?
    @Published private(set) var preview: FillPreview?
    @Published private(set) var busy = false
    @Published private(set) var fileBusy = false
    @Published private(set) var fileMessage = ""
    @Published var blockIdentifier = ""
    @Published var objectNBT = ""
    @Published private(set) var inspectedState = ""
    @Published private(set) var inspectedObject = false
    private var inspection: (point: BlockPosition,revision: UInt64)?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var message = "Click two blocks to select · Shift-click to start again"
    @Published var materialIndex = 0
    @Published var replaceIndex = 0
    @Published var shape: SelectionShape = .box
    @Published private(set) var clipboard: BlockClipboard?
    @Published private(set) var selectedCells: Set<BlockPosition>?
    @Published var filterExpression = ""
    @Published var mixture = ""
    @Published var mixtureSeed = 1
    @Published var gradient = "Random"
    @Published var includeAir = true
    @Published var keepPlacing = false
    @Published var transformAxis: BlockAxis = .y
    @Published var repeatCount = 1
    @Published var stepX = 0
    @Published var stepY = 0
    @Published var stepZ = 0
    let structure: StructureSource?
    private let allowedStates: [String: [String: Set<String>]]
    private let files = WorkPool(name: "Editor files",count: 1)
    @Published var pickingSecond = false
    let document: WorldDocument
    private let changed: @Sendable (DocumentChange) async -> Void
    private var picking: Task<Void,Never>?
    private var pickRevision = 0
    private var action: Task<Void,Never>?
    private var fileTask: Task<Void,Never>?
    private var clipboardTicket = 0
    private var operation: UUID?

    init(document: WorldDocument,structure: StructureSource? = nil,allowedStates: [String: [String: Set<String>]] = [:],changed: @escaping @Sendable (DocumentChange) async -> Void) {
        self.document = document; self.changed = changed; self.structure = structure; self.allowedStates = allowedStates
    }
    var canCancel: Bool { !busy || operation != nil }
    var selection: BlockSelection? { cornerA.map { BlockSelection($0,cornerB ?? $0) } }
    var overlay: SelectionOverlay? {
        guard let selection = preview?.extent ?? selection else { return nil }
        return SelectionOverlay(selection: selection,preview: preview != nil,erase: preview?.clipboard == nil && preview?.state.isAir == true)
    }

    func refreshStatus() async {
        let state = await document.status()
        canUndo = state.canUndo; canRedo = state.canRedo
    }

    func setCorner(_ point: BlockPosition,second: Bool) {
        guard !busy else { return }
        guard abs(point.x) <= 30_000_000,abs(point.z) <= 30_000_000,(-64..<320).contains(point.y) else {
            message = "Selection coordinates must be inside the Overworld"; return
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
                let point = try await ray.pick { try await document.column($0) }
                guard ticket == pickRevision, !Task.isCancelled else { return }
                if let point {
                    if restart { cornerB = nil; pickingSecond = false }
                    setCorner(point,second: second)
                }
                else { message = "No block within 512 blocks; move closer" }
            } catch is CancellationError {
            } catch { if ticket == pickRevision { message = error.localizedDescription } }
        }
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
            let state = erase ? BlockFill.air : chosen.isEmpty ? Self.materials[materialIndex].1 : try BlockState(identifier: chosen)
            preview = try FillPreview(selection: selection,state: state,matching: replace ? Self.materials[replaceIndex].1 : nil,shape: shape,cells: selectedCells,
                predicate: BlockPredicate.parse(filterExpression),pattern: erase ? nil : BlockPattern.parse(mixture,seed: UInt64(bitPattern: Int64(mixtureSeed)),gradient: BlockAxis(rawValue: gradient)))
            message = "\(preview!.label) \(selection.volume.formatted()) blocks · Apply to accept, Cancel to keep the world"
        } catch { message = error.localizedDescription }
    }

    func apply() {
        guard let preview, !busy else { return }
        let retained = keepPlacing && preview.clipboard != nil && preview.moveSource == nil ? preview : nil
        perform(retaining: retained) { document,id in try await document.edit(preview.edits,label: preview.label,id: id) }
    }
    func undo() { perform { document,id in try await document.undo(id: id) } }
    func redo() { perform { document,id in try await document.redo(id: id) } }

    func cancel() {
        if let operation {
            Task {
                let cancelled = await document.cancel(operation)
                if self.operation == operation { message = cancelled ? "Cancelling…" : "Accepting the change; Undo will reverse it" }
            }
        } else if busy { message = "Finishing the file operation…" }
        else { preview = nil; picking?.cancel(); pickRevision += 1; message = "Preview cancelled" }
    }

    func copy(move: Bool = false) {
        guard !busy, let selection else { return }
        picking?.cancel(); pickRevision += 1
        busy = true; let id = UUID(); operation = id; message = "Reading selected blocks…"
        clipboardTicket += 1; let ticket = clipboardTicket, shape = shape, cells = selectedCells
        action = Task {
            defer { busy = false; operation = nil }
            do {
                let raw = try await document.copy(selection,id: id)
                let (value,sourceCells) = try await files.run {
                    let value = raw.filtered(in: selection,shape: shape,cells: cells)
                    return (value,move ? value.positions(at: selection.lower) : nil)
                }
                guard ticket == clipboardTicket else { return }
                clipboard = value; preview = nil
                if move { preview = FillPreview(selection: selection,state: BlockFill.air,clipboard: value,moveSource: selection,sourceCells: sourceCells) }
                message = move ? "Set the destination coordinates, then Apply" : "Copied blocks and block entities; creatures stay in the world"
            } catch is CancellationError { message = "Copy cancelled" }
            catch { message = error.localizedDescription }
        }
    }

    func paste() {
        guard !busy,let clipboard,let point = cornerA else { return }
        let selection = clipboard.selection(at: point)
        do {
            try selection.validateEdit()
            preview = try FillPreview(selection: selection,state: BlockFill.air,clipboard: clipboard,
                predicate: BlockPredicate.parse(filterExpression),includeAir: includeAir,repeatCount: repeatCount,step: SIMD3(stepX,stepY,stepZ))
            message = "Set the destination coordinates, then Apply"
        } catch { message = error.localizedDescription }
    }

    func movePreview(to point: BlockPosition) {
        guard !busy, let current = preview,let clipboard = current.clipboard else { return }
        let selection = clipboard.selection(at: point)
        do {
            try selection.validateEdit()
            var moved = current; moved.selection = selection; preview = moved
        } catch { message = error.localizedDescription }
    }

    func transform(mirror: Bool) {
        guard !busy,let value = preview?.clipboard ?? clipboard else { return }
        let transform = BlockTransform(axis: transformAxis,mirror: mirror),allowed = allowedStates
        busy = true; operation = nil
        action = Task {
            defer { busy = false }
            do {
                let result = try await files.run { try value.transformed(transform,allowed: allowed) }
                if var current = preview,current.clipboard != nil {
                    let destination = result.selection(at: current.selection.lower)
                    try destination.validateEdit()
                    current.clipboard = result; current.selection = destination; preview = current
                }
                clipboard = result
                message = "Clipboard transformed · Apply to accept the placement"
            } catch { message = error.localizedDescription }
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
            } catch { message = error.localizedDescription }
        }
    }

    func sampleBlock() {
        guard !busy,let p = cornerA else { return }
        busy = true
        action = Task {
            defer { busy = false }
            do {
                guard let column = try await document.column(p.column) else { throw WorldError.invalid("Selected column is unavailable") }
                let state = column.sections[p.section]?.state(p.x & 15,p.y & 15,p.z & 15) ?? BlockFill.air
                guard !state.isOmitted else { throw WorldError.invalid("This cell is omitted from the structure") }
                blockIdentifier = state.identifier; message = state.identifier
            } catch { message = error.localizedDescription }
        }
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
                inspection = (p,revision)
                message = object == nil ? "This block has no block-entity NBT" : "Edit the typed NBT, then choose Preview NBT"
            } catch { message = error.localizedDescription }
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
            } catch { message = error.localizedDescription }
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
        } catch { message = error.localizedDescription }
    }

    func importStructure() {
        guard !busy else { return }
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = false
        panel.allowedContentTypes = ["nbt","schem","snbt"].compactMap { UTType(filenameExtension: $0) }
        panel.begin { [weak self] response in
            guard response == .OK,let file = panel.url,let self else { return }
            self.clipboardTicket += 1; let ticket = self.clipboardTicket
            self.fileAction("Reading structure…") {
                let value = try await self.files.run { try StructureFormat.read(file) }
                guard ticket == self.clipboardTicket else { return }
                self.clipboard = value
                self.fileMessage = "Structure imported; select a destination and choose Paste"
            }
        }
    }

    func exportStructure() {
        guard !busy, let clipboard else { return }
        let panel = NSSavePanel(); panel.nameFieldStringValue = "Selection.schem"
        panel.allowedContentTypes = ["schem","nbt","snbt"].compactMap { UTType(filenameExtension: $0) }
        panel.begin { [weak self] response in
            guard response == .OK,let file = panel.url,let self else { return }
            self.fileAction("Writing structure…") {
                try await self.files.run { try StructureFormat.write(clipboard,to: file) }
                self.fileMessage = "Structure exported"
            }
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
                    let value = try await self.document.copy(structure.bounds,id: UUID())
                    try await self.files.run { try structure.saveCopy(value,to: destination) }
                    self.fileMessage = "Structure saved as \(destination.lastPathComponent)"
                } else {
                    let state = try await self.document.exportState()
                    try await self.files.run { try WorldExport.saveCopy(world: state.world,to: destination,view: state.view,sources: state.sources) }
                    self.fileMessage = "World copy saved · revision \(state.view.revision)"
                }
            }
        }
    }

    private func fileAction(_ text: String,work: @escaping @MainActor () async throws -> Void) {
        guard !busy,!fileBusy else { return }
        fileBusy = true; fileMessage = text
        fileTask = Task {
            defer { fileBusy = false }
            do { try await work() }
            catch is CancellationError { fileMessage = "File operation cancelled" }
            catch { fileMessage = error.localizedDescription }
        }
    }

    private func perform(retaining retained: FillPreview? = nil,_ work: @escaping @Sendable (WorldDocument,UUID) async throws -> DocumentChange) {
        guard !busy else { return }
        picking?.cancel(); pickRevision += 1
        busy = true; let id = UUID(); operation = id
        message = "Reading the required blocks…"
        action = Task {
            do {
                let result = try await work(document,id)
                await changed(result)
                preview = retained
                message = "\(result.label) · \(result.changedBlocks.formatted()) blocks · Draft saved"
            } catch is CancellationError { message = "Cancelled; no blocks changed" }
            catch { message = error.localizedDescription }
            operation = nil; busy = false
            await refreshStatus()
        }
    }

    func finish() async {
        picking?.cancel()
        if let operation { _ = await document.cancel(operation) }
        await action?.value
        await fileTask?.value
    }

    func waitForAction() async { await action?.value }
}
