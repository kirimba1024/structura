import Foundation
import Combine

struct FillPreview: Sendable {
    let selection: BlockSelection
    let state: BlockState
    var label: String { state.isAir ? "Erase" : "Fill" }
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
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var message = "Click two blocks to select · Shift-click to start again"
    @Published var materialIndex = 0
    @Published var pickingSecond = false
    let document: WorldDocument
    private let changed: @Sendable (DocumentChange) async -> Void
    private var picking: Task<Void,Never>?
    private var pickRevision = 0
    private var action: Task<Void,Never>?
    private var operation: UUID?

    init(document: WorldDocument,changed: @escaping @Sendable (DocumentChange) async -> Void) {
        self.document = document; self.changed = changed
    }
    var selection: BlockSelection? { cornerA.map { BlockSelection($0,cornerB ?? $0) } }
    var overlay: SelectionOverlay? {
        guard let selection = preview?.selection ?? selection else { return nil }
        return SelectionOverlay(selection: selection,preview: preview != nil,erase: preview?.state.isAir == true)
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

    func propose(erase: Bool) {
        guard !busy, let selection else { return }
        do {
            try selection.validateEdit()
            picking?.cancel(); pickRevision += 1
            preview = FillPreview(selection: selection,state: erase ? BlockFill.air : Self.materials[materialIndex].1)
            message = "\(erase ? "Erase" : "Fill") \(selection.volume.formatted()) blocks · Apply to accept, Cancel to keep the world"
        } catch { message = error.localizedDescription }
    }

    func apply() {
        guard let preview, !busy else { return }
        perform { document,id in try await document.fill(preview.selection,with: preview.state,id: id) }
    }
    func undo() { perform { document,id in try await document.undo(id: id) } }
    func redo() { perform { document,id in try await document.redo(id: id) } }

    func cancel() {
        if let operation {
            Task {
                let cancelled = await document.cancel(operation)
                if self.operation == operation { message = cancelled ? "Cancelling…" : "Accepting the change; Undo will reverse it" }
            }
        } else { preview = nil; picking?.cancel(); pickRevision += 1; message = "Preview cancelled" }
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
    }

    func waitForAction() async { await action?.value }
}
