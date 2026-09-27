import Foundation
import Combine
import AppKit
import UniformTypeIdentifiers

struct FillPreview: Sendable {
    let selection: BlockSelection
    let state: BlockState
    var matching: BlockState? = nil
    var shape: SelectionShape = .box
    var clipboard: BlockClipboard? = nil
    var moveSource: BlockSelection? = nil
    var edits: [RegionEdit] {
        let destination = RegionEdit(selection: selection,state: state,matching: matching,shape: shape,clipboard: clipboard)
        return moveSource.map { [RegionEdit(selection: $0,state: BlockFill.air),destination] } ?? [destination]
    }
    var label: String { moveSource != nil ? "Move" : clipboard != nil ? "Paste" : matching != nil ? "Replace" : state.isAir ? "Erase" : "Fill" }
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
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var message = "Click two blocks to select · Shift-click to start again"
    @Published var materialIndex = 0
    @Published var replaceIndex = 0
    @Published var shape: SelectionShape = .box
    @Published private(set) var clipboard: BlockClipboard?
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

    init(document: WorldDocument,changed: @escaping @Sendable (DocumentChange) async -> Void) {
        self.document = document; self.changed = changed
    }
    var canCancel: Bool { !busy || operation != nil }
    var selection: BlockSelection? { cornerA.map { BlockSelection($0,cornerB ?? $0) } }
    var overlay: SelectionOverlay? {
        guard let selection = preview?.selection ?? selection else { return nil }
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
        picking?.cancel(); pickRevision += 1; preview = nil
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
        cornerA = nil; cornerB = nil; preview = nil; pickingSecond = false
        message = "Click two blocks to select · Shift-click to start again"
    }

    func propose(erase: Bool,replace: Bool = false) {
        guard !busy, let selection else { return }
        do {
            try selection.validateEdit()
            picking?.cancel(); pickRevision += 1
            let chosen = blockIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            let state = erase ? BlockFill.air : chosen.isEmpty ? Self.materials[materialIndex].1 : try BlockState(identifier: chosen)
            preview = FillPreview(selection: selection,state: state,matching: replace ? Self.materials[replaceIndex].1 : nil,shape: shape)
            message = "\(preview!.label) \(selection.volume.formatted()) blocks · Apply to accept, Cancel to keep the world"
        } catch { message = error.localizedDescription }
    }

    func apply() {
        guard let preview, !busy else { return }
        perform { document,id in try await document.edit(preview.edits,label: preview.label,id: id) }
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
        clipboardTicket += 1; let ticket = clipboardTicket
        action = Task {
            defer { busy = false; operation = nil }
            do {
                let value = try await document.copy(selection,id: id)
                guard ticket == clipboardTicket else { return }
                clipboard = value; preview = nil
                if move { preview = FillPreview(selection: selection,state: BlockFill.air,clipboard: value,moveSource: selection) }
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
            preview = FillPreview(selection: selection,state: BlockFill.air,clipboard: clipboard)
            message = "Set the destination coordinates, then Apply"
        } catch { message = error.localizedDescription }
    }

    func movePreview(to point: BlockPosition) {
        guard !busy, let current = preview,let clipboard = current.clipboard else { return }
        let selection = clipboard.selection(at: point)
        do {
            try selection.validateEdit()
            preview = FillPreview(selection: selection,state: current.state,clipboard: clipboard,moveSource: current.moveSource)
        } catch { message = error.localizedDescription }
    }

    func importStructure() {
        guard !busy else { return }
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = false
        panel.allowedContentTypes = ["nbt","schem"].compactMap { UTType(filenameExtension: $0) }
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
        panel.allowedContentTypes = ["schem","nbt"].compactMap { UTType(filenameExtension: $0) }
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
        let panel = NSSavePanel(); panel.nameFieldStringValue = "Edited world"
        panel.message = "Save the accepted edits as a new Minecraft world folder."
        panel.begin { [weak self] response in
            guard response == .OK,let destination = panel.url,let self else { return }
            self.fileAction("Saving a Minecraft world copy…") {
                let state = try await self.document.exportState()
                try await self.files.run { try WorldExport.saveCopy(world: state.world,to: destination,view: state.view,sources: state.sources) }
                self.fileMessage = "World copy saved · revision \(state.view.revision)"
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

    private func perform(_ work: @escaping @Sendable (WorldDocument,UUID) async throws -> DocumentChange) {
        guard !busy else { return }
        picking?.cancel(); pickRevision += 1
        busy = true; let id = UUID(); operation = id
        message = "Reading the required blocks…"
        action = Task {
            do {
                let result = try await work(document,id)
                await changed(result)
                preview = nil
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
