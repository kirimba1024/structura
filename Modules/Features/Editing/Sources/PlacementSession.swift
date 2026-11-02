import Voxel
import Meshing
import Document
import Concurrency
import WorldModel
import Foundation
import Observation

@Observable @MainActor  package final class PlacementSession {
    package var followsCursor = false
    package var hintChanged: (() -> Void)?
    package var hint: EditProposal? { didSet { hintChanged?() } }
    package var stamp: StampPlacement? {
        get { stampValue }
        set { stampValue = newValue; stampSurface = nil; hintPoint = nil; hint = nil }
    }
    package var spacing = 1
    package var planeY: Int?
    package private(set) var reading = false
    package private(set) var blocks = true
    package private(set) var creatures = true
    package var isStamping: Bool { stamp != nil }
    package var confirming: Bool { confirmation.running }

    private let document: WorldDocument
    private let operations: EditingOperations
    private let worker: WorkPool
    private let tracking = InputQueue<BlockRay>()
    private let stamping = InputQueue<BlockRay>()
    private let structureInput = LatestTask()
    private var structureSamples = BrushStrokeSamples()
    private let confirmation = LatestTask()
    private var lastOrigin: SIMD3<Double>?
    private var hintPoint: SIMD3<Double>?
    private var stampValue: StampPlacement?
    private var stampSurface: (ray: BlockRay,hit: BlockRay.Hit)?
    private var gestureView: DocumentView?
    private var structureStroke: StructureStampStroke?
    private var strokeReleased = false
    package var drawingStructureStroke: Bool { structureStroke != nil }
    package var pendingStructureSamples: Int { structureSamples.count }
    package var structureSampleStorageBytes: Int { structureSamples.storageBytes }

    package init(document: WorldDocument,operations: EditingOperations,worker: WorkPool = .inventory) {
        self.document = document; self.operations = operations; self.worker = worker
    }

    package func setContents(blocks: Bool? = nil,creatures: Bool? = nil) -> Bool {
        let blocks = blocks ?? self.blocks,creatures = creatures ?? self.creatures
        guard blocks || creatures,!operations.busy else { return false }
        let changed = blocks != self.blocks || creatures != self.creatures
        self.blocks = blocks; self.creatures = creatures
        if changed { hintPoint = nil; hint = nil }
        return true
    }

    package func track(_ ray: @autoclosure () -> BlockRay?,anchor: BlockPosition,entityOnly: Bool,
                       move: @escaping @MainActor (SIMD3<Double>) -> Void,failed: @escaping @MainActor (Error) -> Void) {
        guard followsCursor,!confirmation.running,!operations.busy,let ray = ray() else { return }
        tracking.send(ray) { [self] ray,_,ticket in
            do {
                let hit = try await hit(ray)
                guard followsCursor,!operations.busy,tracking.accepts(ticket),let hit else { return }
                move(entityOnly ? ray.surfacePoint(hit) : (hit.position+hit.normal-anchor).vector)
            } catch is CancellationError {
            } catch { if tracking.accepts(ticket) { failed(error) } }
        }
    }

    package func trackStamp(_ ray: @autoclosure () -> BlockRay?,failed: @escaping @MainActor (Error) -> Void) {
        guard isStamping,structureStroke == nil,!operations.busy,let ray = ray() else { return }
        tracking.send(ray) { [self] ray,_,ticket in
            do {
                let hit = try await hit(ray)
                guard tracking.accepts(ticket),!operations.busy,let stamp,let hit else { return }
                let target = try stamp.target(on: ray,hit: hit)
                stampSurface = (ray,hit)
                guard hintPoint != target else { return }
                hintPoint = target
                hint = .edit(try stamp.edit(at: target,blocks: blocks,creatures: creatures),label: stamp.label)
            } catch is CancellationError {
            } catch { if tracking.accepts(ticket) { failed(error) } }
        }
    }

    package func transformStamp(clipboard: BlockClipboard,anchor: BlockPosition) throws {
        guard var stamp else { return }
        stamp.clipboard = clipboard; stamp.anchor = anchor
        let target = try stampSurface.map { try stamp.target(on: $0.ray,hit: $0.hit) }
        let proposal = try target.map { EditProposal.edit(try stamp.edit(at: $0,blocks: blocks,creatures: creatures),label: stamp.label) }
        stampValue = stamp
        hintPoint = target
        hint = proposal
    }

    package func waitForTracking() async { await tracking.waitUntilIdle(); await confirmation.wait() }

    package func confirm(_ ray: BlockRay?,anchor: BlockPosition,entityOnly: Bool,move: @escaping @MainActor (SIMD3<Double>) -> Bool,
                 accept: @escaping @MainActor () -> Void,failed: @escaping @MainActor (Error) -> Void) {
        guard !confirmation.running,!operations.busy else { return }
        tracking.cancel()
        guard followsCursor,let ray else { accept(); return }
        confirmation.start { [self] ticket in
            do {
                let hit = try await hit(ray)
                guard confirmation.accepts(ticket),!operations.busy,followsCursor else { return }
                guard let hit else { failed(WorldError.invalid("Point at a block to place the preview")); return }
                let point = entityOnly ? ray.surfacePoint(hit) : (hit.position+hit.normal-anchor).vector
                if move(point) { accept() }
            } catch is CancellationError {
            } catch { if confirmation.accepts(ticket) { failed(error) } }
        }
    }

    package func sampleStamp(_ ray: BlockRay,spaced: Bool,apply: @escaping @MainActor (RegionEdit,SIMD3<Double>) async -> Void,failed: @escaping @MainActor (Error) -> Void) {
        guard structureStroke == nil else { return }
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
                let hit = try await hit(ray,view: view)
                guard stamping.accepts(ticket),let hit else { return }
                let target = try stamp.target(on: ray,hit: hit)
                if let edit = try stampEdit(at: target,spaced: !ordered) { await apply(edit,target) }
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

    package func stampEdit(at point: BlockPosition,spaced: Bool = false) throws -> RegionEdit? {
        try stampEdit(at: point.vector,spaced: spaced)
    }

    package func stampEdit(at point: SIMD3<Double>,spaced: Bool = false) throws -> RegionEdit? {
        guard !operations.busy,let stamp else { return nil }
        if spaced,let previous = lastOrigin {
            let delta = point-previous
            guard max(abs(delta.x),max(abs(delta.y),abs(delta.z))) >= Double(spacing) else { return nil }
        }
        let edit = try stamp.edit(at: point,blocks: blocks,creatures: creatures)
        lastOrigin = point
        return edit
    }

    package func hint(at point: SIMD3<Double>) -> EditProposal? {
        isStamping && hintPoint == point ? hint : nil
    }

    package func waitForStamping() async {
        while stamping.running || structureInput.running {
            await stamping.waitUntilIdle(); await structureInput.wait()
        }
    }

    package func beginStamping(_ stamp: StampPlacement) {
        stopStamping(); freezePlacement()
        self.stamp = stamp
        spacing = max(1,max(stamp.clipboard.size.x,stamp.clipboard.size.z))
    }

    package func beginStructureStroke() -> Bool {
        guard let stamp,!operations.busy else { return false }
        freezeStamping()
        hint = nil
        structureStroke = StructureStampStroke(stamp: stamp,spacing: spacing,blocks: blocks,creatures: creatures)
        strokeReleased = false
        return true
    }

    package func sampleStructureStroke(_ ray: BlockRay,releasing: Bool = false,
                                      changed: @escaping @MainActor (StampStrokePlan) -> Void,
                                      finished: @escaping @MainActor (Bool) -> Void,failed: @escaping @MainActor (Error) -> Void) {
        guard structureStroke != nil,!strokeReleased else { return }
        guard structureSamples.append(ray) else {
            freezeStamping()
            failed(WorldError.invalid("The structure input queue is full; the stroke was cancelled without changing blocks"))
            return
        }
        reading = true; strokeReleased = releasing
        guard !structureInput.running else { return }
        structureInput.start { [self] ticket in
            do {
                if gestureView == nil {
                    let view = await document.snapshot()
                    guard structureInput.accepts(ticket) else { return }
                    gestureView = view
                }
                while structureInput.accepts(ticket),let rays = structureSamples.take() {
                    guard let current = structureStroke,let view = gestureView else { return }
                    var targets: [SIMD3<Double>] = []
                    for ray in rays {
                        try Task.checkCancellation()
                        let surface = try await hit(ray,view: view)
                        guard structureInput.accepts(ticket) else { return }
                        if let surface { targets.append(try current.stamp.target(on: ray,hit: surface)) }
                    }
                    let samples = targets
                    let next = try await worker.runCancellable { check in
                        var next = current
                        for target in samples { try check(); try next.append(target,check: check) }
                        return next
                    }
                    guard structureInput.accepts(ticket),structureStroke != nil else { return }
                    structureStroke = next
                    if next.edits.count != current.edits.count { changed(try StampStrokePlan(next.edits)) }
                }
                guard structureInput.accepts(ticket) else { return }
                reading = false
                if strokeReleased,let stroke = structureStroke {
                    structureStroke = nil; gestureView = nil; strokeReleased = false
                    structureSamples = BrushStrokeSamples()
                    finished(!stroke.edits.isEmpty)
                }
            } catch {
                guard structureInput.accepts(ticket) else { return }
                freezeStamping()
                if !(error is CancellationError) { failed(error) }
            }
        }
    }

    private func hit(_ ray: BlockRay,view: DocumentView? = nil) async throws -> BlockRay.Hit? {
        let documentBounds = await document.bounds
        let bounds = ray.bounds ?? documentBounds
        var ray = ray
        if let bounds { ray.bounds = bounds; ray.stopsAtUnavailable = true }
        let hit = try await ray.hit { address in
            if let view { return try await self.document.buildingColumn(address,view: view) }
            return try await self.document.buildingColumn(address)
        }
        if let hit { return hit }
        return bounds.flatMap { ray.planeHit(y: planeY ?? $0.lower.y,inside: $0) }
    }

    package func freezePlacement() {
        confirmation.cancel()
        followsCursor = false
        tracking.cancel()
    }

    package func freezeStamping() {
        stamping.cancel()
        structureInput.cancel(); structureSamples = BrushStrokeSamples()
        tracking.cancel(); hintPoint = nil
        lastOrigin = nil; gestureView = nil
        structureStroke = nil; strokeReleased = false
        if reading { reading = false }
    }

    package func stopStamping() { freezeStamping(); stamp = nil }
    package func stop() { stopStamping(); freezePlacement() }
}
