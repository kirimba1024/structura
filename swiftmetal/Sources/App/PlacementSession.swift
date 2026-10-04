import Foundation
import Combine

@MainActor final class PlacementSession: ObservableObject {
    @Published var followsCursor = false
    @Published var stamp: StampPlacement?
    @Published var spacing = 1
    @Published private(set) var reading = false
    @Published private(set) var blocks = true
    @Published private(set) var creatures = true
    var isStamping: Bool { stamp != nil }

    private let document: WorldDocument
    private let operations: EditingOperations
    private let tracking = LatestTask()
    private let stamping = LatestTask()
    private var placementRay: BlockRay?
    private var stampRay: BlockRay?
    private var clicks: [BlockRay] = []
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
        placementRay = ray
        guard !tracking.running else { return }
        tracking.start { [self] ticket in
            while let ray = placementRay,followsCursor,tracking.accepts(ticket) {
                placementRay = nil
                do {
                    let hit = try await ray.hit { try await self.document.column($0) }
                    guard followsCursor,tracking.accepts(ticket),let hit else { continue }
                    let p = hit.position,n = hit.normal
                    move(BlockPosition(x: p.x+n.x-anchor.x,y: p.y+n.y-anchor.y,z: p.z+n.z-anchor.z))
                } catch is CancellationError { return }
                catch { if tracking.accepts(ticket) { failed(error) } }
                try? await Task.sleep(for: .milliseconds(35))
            }
        }
    }

    func sampleStamp(_ ray: BlockRay,spaced: Bool,apply: @escaping @MainActor (RegionEdit) async -> Void,failed: @escaping @MainActor (Error) -> Void) {
        guard isStamping,!operations.busy || stamping.running else { return }
        if spaced { stampRay = ray }
        else {
            guard clicks.count < 16 else { failed(WorldError.invalid("Wait for the pending stamps to finish")); return }
            clicks.append(ray)
            stampRay = nil
        }
        guard !stamping.running else { return }
        reading = true
        stamping.start { [self] ticket in
            defer { if stamping.accepts(ticket) { reading = false } }
            do {
                while stamping.accepts(ticket),let pending = nextStampInput() {
                    if operations.busy { await operations.waitForAction() }
                    guard stamping.accepts(ticket),let stamp else { return }
                    if !pending.spaced || gestureView == nil {
                        gestureView = await document.snapshot()
                        lastOrigin = nil
                    }
                    guard stamping.accepts(ticket),let view = gestureView else { return }
                    let hit = try await pending.ray.hit { try await self.document.column($0,view: view) }
                    guard stamping.accepts(ticket),let hit else { continue }
                    let p = hit.position,n = hit.normal,a = stamp.anchor
                    let target = BlockPosition(x: p.x+n.x-a.x,y: p.y+n.y-a.y,z: p.z+n.z-a.z)
                    if let edit = try stampEdit(at: target,spaced: pending.spaced) { await apply(edit) }
                }
            } catch {
                guard stamping.accepts(ticket) else { return }
                freezeStamping()
                if !(error is CancellationError) { failed(error) }
            }
        }
    }

    private func nextStampInput() -> (ray: BlockRay,spaced: Bool)? {
        if !clicks.isEmpty { return (clicks.removeFirst(),false) }
        guard let ray = stampRay else { return nil }
        stampRay = nil
        return (ray,true)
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

    func waitForStamping() async { await stamping.wait() }

    func freezePlacement() {
        followsCursor = false; placementRay = nil
        tracking.cancel()
    }

    func freezeStamping() {
        stamping.cancel()
        stampRay = nil; lastOrigin = nil; gestureView = nil; clicks.removeAll()
        if reading { reading = false }
    }

    func stopStamping() { freezeStamping(); stamp = nil }
    func stop() { stopStamping(); freezePlacement() }
}
