import Voxel
import Meshing
import MapsCore
import Document
import Concurrency
import WorldModel
import Foundation
import Observation

@Observable @MainActor final class PlacementSession {
    var followsCursor = false
    var hintChanged: (() -> Void)?
    var hint: EditProposal? { didSet { hintChanged?() } }
    var stamp: StampPlacement? { didSet { if stamp == nil { hint = nil } } }
    var spacing = 1
    private(set) var reading = false
    private(set) var blocks = true
    private(set) var creatures = true
    var isStamping: Bool { stamp != nil }
    var confirming: Bool { confirmation.running }

    private let document: WorldDocument
    private let operations: EditingOperations
    private let tracking = InputQueue<BlockRay>()
    private let stamping = InputQueue<BlockRay>()
    private let confirmation = LatestTask()
    private var lastOrigin: SIMD3<Double>?
    private var hintPoint: SIMD3<Double>?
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

    func track(_ ray: BlockRay,anchor: BlockPosition,entityOnly: Bool,move: @escaping @MainActor (SIMD3<Double>) -> Void,failed: @escaping @MainActor (Error) -> Void) {
        guard followsCursor,!confirmation.running,!operations.busy else { return }
        tracking.send(ray) { [self] ray,_,ticket in
            do {
                let hit = try await ray.hit { try await self.document.column($0) }
                guard followsCursor,!operations.busy,tracking.accepts(ticket),let hit else { return }
                move(entityOnly ? ray.surfacePoint(hit) : (hit.position+hit.normal-anchor).vector)
            } catch is CancellationError {
            } catch { if tracking.accepts(ticket) { failed(error) } }
        }
    }

    func trackStamp(_ ray: BlockRay,failed: @escaping @MainActor (Error) -> Void) {
        guard isStamping,!operations.busy else { return }
        tracking.send(ray) { [self] ray,_,ticket in
            do {
                let hit = try await ray.hit { try await document.column($0) }
                guard tracking.accepts(ticket),!operations.busy,let stamp,let hit else { return }
                let target = try stamp.target(on: ray,hit: hit)
                guard hintPoint != target else { return }
                hintPoint = target
                hint = .edit(try stamp.edit(at: target,blocks: blocks,creatures: creatures),label: "Duplicate")
            } catch is CancellationError {
            } catch { if tracking.accepts(ticket) { failed(error) } }
        }
    }

    func waitForTracking() async { await tracking.waitUntilIdle(); await confirmation.wait() }

    func confirm(_ ray: BlockRay?,anchor: BlockPosition,entityOnly: Bool,move: @escaping @MainActor (SIMD3<Double>) -> Bool,
                 accept: @escaping @MainActor () -> Void,failed: @escaping @MainActor (Error) -> Void) {
        guard !confirmation.running,!operations.busy else { return }
        tracking.cancel()
        guard followsCursor,let ray else { accept(); return }
        confirmation.start { [self] ticket in
            do {
                let hit = try await ray.hit { try await document.column($0) }
                guard confirmation.accepts(ticket),!operations.busy,followsCursor else { return }
                guard let hit else { failed(WorldError.invalid("Point at a block to place the preview")); return }
                let point = entityOnly ? ray.surfacePoint(hit) : (hit.position+hit.normal-anchor).vector
                if move(point) { accept() }
            } catch is CancellationError {
            } catch { if confirmation.accepts(ticket) { failed(error) } }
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
                let target = try stamp.target(on: ray,hit: hit)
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
        try stampEdit(at: point.vector,spaced: spaced)
    }

    func stampEdit(at point: SIMD3<Double>,spaced: Bool = false) throws -> RegionEdit? {
        guard !operations.busy,let stamp else { return nil }
        if spaced,let previous = lastOrigin {
            let delta = point-previous
            guard max(abs(delta.x),max(abs(delta.y),abs(delta.z))) >= Double(spacing) else { return nil }
        }
        let edit = try stamp.edit(at: point,blocks: blocks,creatures: creatures)
        lastOrigin = point
        return edit
    }

    func waitForStamping() async { await stamping.waitUntilIdle() }

    func freezePlacement() {
        confirmation.cancel()
        followsCursor = false
        tracking.cancel()
    }

    func freezeStamping() {
        stamping.cancel()
        tracking.cancel(); hintPoint = nil
        lastOrigin = nil; gestureView = nil
        if reading { reading = false }
    }

    func stopStamping() { freezeStamping(); stamp = nil }
    func stop() { stopStamping(); freezePlacement() }
}
