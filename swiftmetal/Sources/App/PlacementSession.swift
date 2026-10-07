import Foundation
import Observation

@Observable @MainActor final class PlacementSession {
    var followsCursor = false
    var stamp: StampPlacement?
    var spacing = 1
    private(set) var reading = false
    private(set) var blocks = true
    private(set) var creatures = true
    var isStamping: Bool { stamp != nil }

    private let document: WorldDocument
    private let operations: EditingOperations
    private let tracking = InputQueue<BlockRay>()
    private let stamping = InputQueue<BlockRay>()
    private var lastOrigin: BlockPosition?
    private var gestureView: DocumentView?

    init(document: WorldDocument,operations: EditingOperations) {
        self.document = document; self.operations = operations
    }

    func setContents(blocks: Bool? = nil,creatures: Bool? = nil) -> Bool {
        let blocks = blocks ?? self.blocks,creatures = creatures ?? self.creatures
        guard blocks || creatures,!operations.busy else { return false }
        self.blocks = blocks; self.creatures = creatures
        return true
    }

    func track(_ ray: BlockRay,anchor: BlockPosition,move: @escaping @MainActor (BlockPosition) -> Void,failed: @escaping @MainActor (Error) -> Void) {
        guard followsCursor,!operations.busy else { return }
        tracking.send(ray) { [self] ray,_,ticket in
            do {
                let hit = try await ray.hit { try await self.document.column($0) }
                guard followsCursor,!operations.busy,tracking.accepts(ticket),let hit else { return }
                move(hit.position+hit.normal-anchor)
            } catch is CancellationError {
            } catch { if tracking.accepts(ticket) { failed(error) } }
        }
    }

    func sampleStamp(_ ray: BlockRay,spaced: Bool,apply: @escaping @MainActor (RegionEdit) async -> Void,failed: @escaping @MainActor (Error) -> Void) {
        guard isStamping,!operations.busy || stamping.running else { return }
        let accepted = stamping.send(ray,ordered: !spaced) { [self] ray,ordered,ticket in
            do {
                if operations.busy { await operations.waitForAction() }
                guard stamping.accepts(ticket),let stamp else { return }
                if ordered || gestureView == nil {
                    let view = await document.snapshot()
                    guard stamping.accepts(ticket) else { return }
                    gestureView = view
                    lastOrigin = nil
                }
                guard let view = gestureView else { return }
                let hit = try await ray.hit { try await self.document.column($0,view: view) }
                guard stamping.accepts(ticket),let hit else { return }
                let target = hit.position+hit.normal-stamp.anchor
                if let edit = try stampEdit(at: target,spaced: !ordered) { await apply(edit) }
            } catch {
                guard stamping.accepts(ticket) else { return }
                freezeStamping()
                if !(error is CancellationError) { failed(error) }
            }
        } finished: { [self] _ in
            reading = false
        }
        if accepted { reading = true }
        else { failed(WorldError.invalid("Wait for the pending stamps to finish")) }
    }

    func stampEdit(at point: BlockPosition,spaced: Bool = false) throws -> RegionEdit? {
        guard !operations.busy,let stamp else { return nil }
        if spaced,let previous = lastOrigin {
            let delta = point.vector-previous.vector
            guard max(abs(delta.x),max(abs(delta.y),abs(delta.z))) >= Double(spacing) else { return nil }
        }
        let edit = try stamp.edit(at: point,blocks: blocks,creatures: creatures)
        lastOrigin = point
        return edit
    }

    func waitForStamping() async { await stamping.waitUntilIdle() }

    func freezePlacement() {
        followsCursor = false
        tracking.cancel()
    }

    func freezeStamping() {
        stamping.cancel()
        lastOrigin = nil; gestureView = nil
        if reading { reading = false }
    }

    func stopStamping() { freezeStamping(); stamp = nil }
    func stop() { stopStamping(); freezePlacement() }
}
