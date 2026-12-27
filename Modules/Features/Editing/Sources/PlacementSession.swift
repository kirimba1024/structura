import Concurrency
import Document
import Formats
import Foundation
import Meshing
import Observation
import Voxel
import WorldModel

@Observable @MainActor package final class PlacementSession {
    package var followsCursor = false
    var awaitingTarget = false
    package internal(set) var pinnedCopy = false
    package var hintChanged: (() -> Void)?
    package var targetRefined: ((SIMD3<Double>) -> Void)?
    private var hintValue: EditProposal?
    package var hint: EditProposal? {
        get { hintValue }
        set {
            let previous = hintValue
            hintValue = newValue
            if previous != nil || newValue != nil { hintChanged?() }
        }
    }
    package func takeHint() -> EditProposal? {
        let result = hintValue
        hintValue = nil
        return result
    }
    package var stamp: StampPlacement? {
        get { stampValue }
        set {
            if newValue != nil || stampValue != nil { stampID = UUID() }
            stampValue = newValue
            reservedItemStamp = nil
            stampSurface = nil
            hintPoint = nil
            hint = nil
        }
    }
    package var anchor: BlockPosition?
    package var spacing = 1
    package var options = PasteOptions()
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
    package final class CursorRequest: Sendable {
        package let ray: BlockRay
        fileprivate let predicts: Bool
        fileprivate init(_ ray: BlockRay, predicts: Bool) {
            self.ray = ray
            self.predicts = predicts
        }
    }
    private struct TrackingContext: Equatable {
        let content: UUID?
        let revision: UInt64
        let anchor: BlockPosition
        let plane: Int?
        let entityOnly: Bool
    }
    private var trackingContext: TrackingContext?
    private var cursorRequest: CursorRequest?
    private var trackingSurface: BlockRay.Hit?
    private var provisionalPoint: SIMD3<Double>?
    package var pendingCursor: CursorRequest? { cursorRequest?.predicts == true ? cursorRequest : nil }
    package var isProvisional: Bool { provisionalPoint != nil }
    private var lastOrigin: SIMD3<Double>?
    private var hintPoint: SIMD3<Double>?
    private var stampValue: StampPlacement?
    private var reservedItemStamp: StampPlacement?
    private var stampID = UUID()
    package var contentID: UUID { stampID }
    package struct HistoryState: Equatable {
        fileprivate let id: UUID
        fileprivate let stamp: StampPlacement?
        fileprivate let blocks: Bool
        fileprivate let creatures: Bool
        fileprivate let followsCursor: Bool
        fileprivate let pinnedCopy: Bool
        fileprivate let anchor: BlockPosition?
        package static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id && lhs.blocks == rhs.blocks && lhs.creatures == rhs.creatures && lhs.followsCursor == rhs.followsCursor
                && lhs.pinnedCopy == rhs.pinnedCopy && lhs.anchor == rhs.anchor
        }
    }
    package var historyState: HistoryState {
        HistoryState(id: stampID, stamp: stampValue, blocks: blocks, creatures: creatures, followsCursor: followsCursor, pinnedCopy: pinnedCopy, anchor: anchor)
    }
    package func restoreHistory(_ state: HistoryState) {
        freezeStamping()
        freezePlacement()
        stamp = state.stamp
        stampID = state.id
        blocks = state.blocks
        creatures = state.creatures
        followsCursor = state.followsCursor
        pinnedCopy = state.pinnedCopy
        anchor = state.anchor
    }
    private var stampSurface: (ray: BlockRay, hit: BlockRay.Hit)?
    private var gestureView: DocumentView?
    private var structureStroke: StructureStampStroke?
    package private(set) var strokePreview: EntityStrokePreview?
    package func clearStrokePreview() { strokePreview = nil }
    private var strokeReleased = false
    package var drawingStructureStroke: Bool { structureStroke != nil }
    var releasingStructureStroke: Bool { structureStroke != nil && strokeReleased }
    package var pendingStructureSamples: Int { structureSamples.count }
    package var structureSampleStorageBytes: Int { structureSamples.storageBytes }

    package init(document: WorldDocument, operations: EditingOperations, worker: WorkPool = .inventory) {
        self.document = document
        self.operations = operations
        self.worker = worker
    }

    package func setContents(blocks: Bool? = nil, creatures: Bool? = nil) -> Bool {
        let blocks = blocks ?? self.blocks
        let creatures = creatures ?? self.creatures
        guard blocks || creatures, !operations.busy else { return false }
        let changed = blocks != self.blocks || creatures != self.creatures
        self.blocks = blocks
        self.creatures = creatures
        if changed {
            hintPoint = nil
            hint = nil
        }
        return true
    }

    @discardableResult package func track(
        _ ray: @autoclosure () -> BlockRay?, anchor: BlockPosition, entityOnly: Bool, dataVersion: Int? = nil,
        predicting: Bool = false, content: UUID? = nil, revision: UInt64 = 0,
        move: @escaping @MainActor (SIMD3<Double>) -> Void, failed: @escaping @MainActor (Error) -> Void
    ) -> Bool {
        guard followsCursor, !confirmation.running, !operations.busy, let ray = ray() else { return false }
        let context = TrackingContext(content: content, revision: revision, anchor: anchor, plane: planeY, entityOnly: entityOnly)
        if trackingContext != context {
            tracking.cancel()
            resetCursor()
            trackingContext = context
        }
        let request = CursorRequest(ray, predicts: predicting && !entityOnly)
        cursorRequest = request
        if request.predicts, let surface = trackingSurface, let projected = ray.projectedHit(on: surface) {
            let point = (projected.position + projected.normal - anchor).vector
            provisionalPoint = point
            move(point)
        }
        tracking.send(ray) { [self] ray, _, ticket in
            do {
                let target = try await target(ray, anchor: anchor, entityOnly: entityOnly, dataVersion: dataVersion)
                guard followsCursor, !operations.busy, tracking.accepts(ticket), trackingContext == context else { return }
                guard let target else {
                    if cursorRequest === request, request.predicts { failed(WorldError.invalid("Point at a block to place the preview")) }
                    return
                }
                trackingSurface = target.surface
                guard cursorRequest === request else { return }
                cursorRequest = nil
                provisionalPoint = nil
                move(target.point)
                targetRefined?(target.point)
            } catch is CancellationError {
            } catch { if tracking.accepts(ticket), cursorRequest === request { failed(error) } }
        }
        return true
    }

    package func trackStamp(_ ray: @autoclosure () -> BlockRay?, failed: @escaping @MainActor (Error) -> Void) {
        guard isStamping, structureStroke == nil, !operations.busy, let ray = ray() else { return }
        let content = stampID
        let request = CursorRequest(ray, predicts: false)
        cursorRequest = request
        tracking.send(ray) { [self] ray, _, ticket in
            defer { if cursorRequest === request { cursorRequest = nil } }
            do {
                let hit = try await hit(ray)
                guard tracking.accepts(ticket), cursorRequest === request, stampID == content, !operations.busy, let stamp else { return }
                guard let hit else {
                    stampSurface = nil
                    hintPoint = nil
                    hint = nil
                    return
                }
                let target = try stamp.target(on: ray, hit: hit)
                stampSurface = (ray, hit)
                guard hintPoint != target || stamp.isSingleDroppedItem && reservedItemStamp == nil else { return }
                hintPoint = target
                hint = .edit(try stampEdit(stamp, at: target), label: stamp.label)
            } catch is CancellationError {
            } catch {
                if tracking.accepts(ticket), cursorRequest === request, stampID == content {
                    stampSurface = nil
                    hintPoint = nil
                    hint = nil
                    failed(error)
                }
            }
        }
    }

    func stopHover(clearingStamp: Bool) {
        tracking.cancel()
        if clearingStamp {
            cursorRequest = nil
            stampSurface = nil
            hintPoint = nil
            if hint != nil { hint = nil }
        }
    }

    package func transformStamp(clipboard: BlockClipboard, anchor: BlockPosition) throws {
        try transformStamp(content: PlacementContent(clipboard), anchor: anchor)
    }

    func transformStamp(content: PlacementContent, anchor: BlockPosition, blocks: Bool? = nil, creatures: Bool? = nil) throws {
        guard var stamp else {
            if blocks != nil || creatures != nil { _ = setContents(blocks: blocks, creatures: creatures) }
            return
        }
        let blocks = blocks ?? self.blocks
        let creatures = creatures ?? self.creatures
        stamp.content = content
        stamp.anchor = anchor
        let target = try stampSurface.map { try stamp.target(on: $0.ray, hit: $0.hit) }
        let proposal = try target.map { EditProposal.edit(try stamp.edit(at: $0, blocks: blocks, creatures: creatures), label: stamp.label) }
        self.blocks = blocks
        self.creatures = creatures
        stampValue = stamp
        reservedItemStamp = nil
        self.anchor = anchor
        stampID = UUID()
        hintPoint = target
        hint = proposal
    }

    package func waitForTracking() async {
        await tracking.waitUntilIdle()
        await confirmation.wait()
    }

    package func confirm(
        _ ray: BlockRay?, anchor: BlockPosition, entityOnly: Bool, dataVersion: Int? = nil, predicting: Bool = false,
        move: @escaping @MainActor (SIMD3<Double>) -> Bool,
        accept: @escaping @MainActor () -> Void, failed: @escaping @MainActor (Error) -> Void
    ) {
        guard !confirmation.running, !operations.busy else { return }
        let ray = ray ?? pendingCursor?.ray
        tracking.cancel()
        guard followsCursor, let ray else {
            accept()
            return
        }
        cursorRequest = CursorRequest(ray, predicts: !entityOnly && (predicting || pendingCursor != nil))
        confirmation.start { [self] ticket in
            do {
                let target = try await target(ray, anchor: anchor, entityOnly: entityOnly, dataVersion: dataVersion)
                guard confirmation.accepts(ticket), !operations.busy, followsCursor else { return }
                guard let target else {
                    failed(WorldError.invalid("Point at a block to place the preview"))
                    return
                }
                let pending = cursorRequest
                let provisional = provisionalPoint
                cursorRequest = nil
                provisionalPoint = nil
                trackingSurface = target.surface
                if move(target.point) {
                    targetRefined?(target.point)
                    accept()
                } else {
                    cursorRequest = pending
                    provisionalPoint = provisional
                }
            } catch is CancellationError {
            } catch { if confirmation.accepts(ticket) { failed(error) } }
        }
    }

    package func sampleStamp(
        _ ray: BlockRay, spaced: Bool, apply: @escaping @MainActor (RegionEdit, SIMD3<Double>) async -> Void, failed: @escaping @MainActor (Error) -> Void
    ) {
        guard structureStroke == nil else { return }
        guard isStamping, !operations.busy || stamping.running else { return }
        let accepted = stamping.send(ray, ordered: !spaced) { [self] ray, ordered, ticket in
            do {
                if operations.busy { await operations.waitForAction() }
                guard stamping.accepts(ticket), let stamp else { return }
                if ordered || gestureView == nil {
                    let view = await document.snapshot()
                    guard stamping.accepts(ticket) else { return }
                    gestureView = view
                    lastOrigin = nil
                }
                guard let view = gestureView else { return }
                let hit = try await hit(ray, view: view)
                guard stamping.accepts(ticket), let hit else { return }
                let target = try stamp.target(on: ray, hit: hit)
                if let edit = try stampEdit(at: target, spaced: !ordered) { await apply(edit, target) }
            } catch {
                guard stamping.accepts(ticket) else { return }
                freezeStamping()
                if !(error is CancellationError) { failed(error) }
            }
        } finished: { [self] _ in
            reading = false
        }
        if accepted { reading = true } else { failed(WorldError.invalid("Wait for the pending stamps to finish")) }
    }

    package func stampEdit(at point: BlockPosition, spaced: Bool = false) throws -> RegionEdit? {
        try stampEdit(at: point.vector, spaced: spaced)
    }

    package func stampEdit(at point: SIMD3<Double>, spaced: Bool = false) throws -> RegionEdit? {
        guard !operations.busy, let stamp else { return nil }
        if spaced, let previous = lastOrigin {
            let delta = point - previous
            guard max(abs(delta.x), max(abs(delta.y), abs(delta.z))) >= Double(spacing) else { return nil }
        }
        let edit = try stampEdit(stamp, at: point)
        reservedItemStamp = nil
        lastOrigin = point
        return edit
    }

    private func stampEdit(_ stamp: StampPlacement, at point: SIMD3<Double>) throws -> RegionEdit {
        guard stamp.isSingleDroppedItem, let entities = stamp.clipboard.entities else {
            return try stamp.edit(at: point, blocks: blocks, creatures: creatures)
        }
        var copy = reservedItemStamp ?? stamp
        if reservedItemStamp == nil {
            copy.clipboard.entities = try EntityTree.translated(
                entities, by: .zero, copy: true, dataVersion: stamp.clipboard.dataVersion, scope: .entity)
            reservedItemStamp = copy
        }
        return try copy.edit(at: point, blocks: blocks, creatures: creatures, preserveEntityIDs: true)
    }

    package func hint(at point: SIMD3<Double>) -> EditProposal? {
        isStamping && hintPoint == point ? hint : nil
    }

    package func waitForStamping() async {
        while stamping.running || structureInput.running {
            await stamping.waitUntilIdle()
            await structureInput.wait()
        }
    }

    package func beginStamping(_ stamp: StampPlacement) {
        stopStamping()
        freezePlacement()
        self.stamp = stamp
        spacing = max(1, max(stamp.clipboard.size.x, stamp.clipboard.size.z))
    }

    package func beginStructureStroke(consumingHint: Bool = false) -> Bool {
        guard let stamp, !operations.busy else { return false }
        if consumingHint { _ = takeHint() }
        freezeStamping(preservingPreview: consumingHint)
        structureStroke = StructureStampStroke(stamp: stamp, spacing: spacing, blocks: blocks, creatures: creatures)
        strokeReleased = false
        return true
    }

    package func sampleStructureStroke(
        _ ray: BlockRay, releasing: Bool = false,
        changed: @escaping @MainActor (StampStrokePlan, Bool) -> Void,
        missed: @escaping @MainActor () -> Void,
        finished: @escaping @MainActor (StructureStampStroke) -> Void, failed: @escaping @MainActor (Error) -> Void
    ) {
        guard structureStroke != nil, !strokeReleased else { return }
        guard structureSamples.append(ray) else {
            freezeStamping()
            failed(WorldError.invalid("The structure input queue is full; the stroke was cancelled without changing blocks"))
            return
        }
        reading = true
        strokeReleased = releasing
        guard !structureInput.running else { return }
        structureInput.start { [self] ticket in
            do {
                if gestureView == nil {
                    let view = await document.snapshot()
                    guard structureInput.accepts(ticket) else { return }
                    gestureView = view
                }
                while structureInput.accepts(ticket), let rays = structureSamples.take() {
                    guard let current = structureStroke, let view = gestureView else { return }
                    var targets: [SIMD3<Double>] = []
                    for ray in rays {
                        try Task.checkCancellation()
                        let surface = try await hit(ray, view: view)
                        guard structureInput.accepts(ticket) else { return }
                        if let surface { targets.append(try current.stamp.target(on: ray, hit: surface)) }
                    }
                    let samples = targets
                    let result = try await worker.runCancellable { check in
                        var next = current
                        for target in samples {
                            try check()
                            try next.append(target, check: check)
                        }
                        let preview = next.edits.count != current.edits.count ? try next.entityPreview(check: check) : nil
                        return (next, preview)
                    }
                    guard structureInput.accepts(ticket), structureStroke != nil else { return }
                    let next = result.0
                    structureStroke = next
                    if next.edits.count != current.edits.count {
                        strokePreview = result.1
                        let preservesHint = current.edits.isEmpty && next.edits.count == 1 && samples.first == hintPoint
                        changed(try StampStrokePlan(next.edits), preservesHint)
                    } else if next.edits.isEmpty {
                        missed()
                    }
                }
                guard structureInput.accepts(ticket) else { return }
                reading = false
                if strokeReleased, let stroke = structureStroke {
                    structureStroke = nil
                    gestureView = nil
                    strokeReleased = false
                    structureSamples = BrushStrokeSamples()
                    finished(stroke)
                }
            } catch {
                guard structureInput.accepts(ticket) else { return }
                freezeStamping()
                if !(error is CancellationError) { failed(error) }
            }
        }
    }

    private func target(_ ray: BlockRay, anchor: BlockPosition, entityOnly: Bool, dataVersion: Int?) async throws
        -> (point: SIMD3<Double>, surface: BlockRay.Hit?)?
    {
        if entityOnly { return try await entitySupport(ray, dataVersion: dataVersion, usingStructurePlane: true).map { ($0.point, nil) } }
        return try await hit(ray).map { (($0.position + $0.normal - anchor).vector, $0) }
    }

    package func entitySupport(_ ray: BlockRay, dataVersion: Int?, usingStructurePlane: Bool = false) async throws -> BlockRay.CollisionContact? {
        let documentBounds = await document.bounds
        var ray = ray
        ray.bounds = ray.bounds ?? documentBounds
        let document = document
        if let surface = try await ray.collisionContact(dataVersion: dataVersion, read: { try await document.buildingColumn($0) }) { return surface }
        guard usingStructurePlane, let bounds = documentBounds, let hit = ray.planeHit(y: planeY ?? bounds.lower.y, inside: ray.bounds ?? bounds) else {
            return nil
        }
        return BlockRay.CollisionContact(point: ray.surfacePoint(hit), normal: hit.normal)
    }

    private func hit(_ ray: BlockRay, view: DocumentView? = nil) async throws -> BlockRay.Hit? {
        let documentBounds = await document.bounds
        let bounds = ray.bounds ?? documentBounds
        var ray = ray
        if let bounds {
            ray.bounds = bounds
            ray.stopsAtUnavailable = true
        }
        let hit = try await ray.hit { address in
            if let view { return try await self.document.buildingColumn(address, view: view) }
            return try await self.document.buildingColumn(address)
        }
        if let hit { return hit }
        return bounds.flatMap { ray.planeHit(y: planeY ?? $0.lower.y, inside: $0) }
    }

    package func freezePlacement() {
        confirmation.cancel()
        followsCursor = awaitingTarget
        tracking.cancel()
        resetCursor()
    }

    private func resetCursor() {
        cursorRequest = nil
        provisionalPoint = nil
        trackingSurface = nil
        trackingContext = nil
    }

    package func freezeStamping(preservingPreview: Bool = false) {
        let keepPreview = preservingPreview && structureStroke == nil
        if !keepPreview { pinnedCopy = false }
        stamping.cancel()
        structureInput.cancel()
        structureSamples = BrushStrokeSamples()
        tracking.cancel()
        if !keepPreview {
            hintPoint = nil
            hint = nil
        }
        resetCursor()
        lastOrigin = nil
        gestureView = nil
        structureStroke = nil
        strokePreview = nil
        strokeReleased = false
        if reading { reading = false }
    }

    package func stopStamping() {
        freezeStamping()
        stamp = nil
        anchor = nil
    }
    package func stop() {
        stopStamping()
        freezePlacement()
    }
}
