import Concurrency
import Foundation
import Meshing
import Observation
import Voxel
import WorldModel

struct BrushGestureContext: Equatable {
    let tool: PointerTool
    let settings: BrushSettings
    let input: BrushEditInput
    let plane: Int?
    let terrain: TerrainBrushInput?
    let immediate: Bool
    let content: UUID
    let spacing: Int
    let blocks: Bool
    let creatures: Bool
}

struct QueuedBrushGesture {
    let structure: Bool
    var rays: [BlockRay]
    var released = false
}

@Observable @MainActor final class EditingGestureQueue {
    static let capacity = 64
    let work = LatestTask()
    var context: BrushGestureContext?
    var gestures: [QueuedBrushGesture] = []
    var samples = 0
    var replaying = false
    var receiving: Bool { gestures.last?.released == false }
    var pending: Bool { !gestures.isEmpty }

    func cancel() {
        work.cancel()
        context = nil
        gestures = []
        samples = 0
    }
}

extension EditingSession {
    private var waitsForIsolatedBrushScene: Bool {
        guard isolationWork.running, let acceptedIsolationStroke, let isolationPresentation else { return false }
        return isolationPresentation.revision < acceptedIsolationStroke.revision
    }

    private var brushGestureContext: BrushGestureContext {
        BrushGestureContext(
            tool: brushModel.pointerTool, settings: brushSettings, input: brushEditInput(for: brushModel.pointerTool), plane: brushModel.planeY,
            terrain: terrainHoverInput,
            immediate: brushModel.applyImmediately, content: placement.contentID, spacing: placement.spacing,
            blocks: placement.blocks, creatures: placement.creatures)
    }

    var defersBrushGesture: Bool {
        !gestureQueue.replaying && !retired
            && (operations.active?.kind == .change || gestureQueue.pending
                || waitsToApplyBrushPreview || waitsForIsolatedBrushScene
                || strokeState.release == .immediate
                || brushModel.applyImmediately
                    && (placement.releasingStructureStroke || preparing && usesTerrainBrush && strokeOutline != nil))
    }

    package var pendingBrushGestures: Int { gestureQueue.gestures.count }
    package var pendingBrushSamples: Int { gestureQueue.samples }
    package var receivingStructureStroke: Bool {
        gestureQueue.receiving ? gestureQueue.gestures.last?.structure == true : placement.drawingStructureStroke
    }

    func enqueueBrushGesture(_ ray: BlockRay, structure: Bool) -> Bool {
        guard defersBrushGesture else { return false }
        guard !gestureQueue.receiving, gestureQueue.gestures.count < EditingGestureQueue.capacity,
            gestureQueue.samples < BrushStrokeSamples.capacity
        else {
            cancelStroke()
            fail(WorldError.invalid("The brush input queue is full; pending strokes were cancelled. Accepted edits are kept"))
            return true
        }
        if gestureQueue.context == nil { gestureQueue.context = brushGestureContext }
        gestureQueue.gestures.append(QueuedBrushGesture(structure: structure, rays: [ray]))
        gestureQueue.samples += 1
        drainBrushGestures()
        return true
    }

    @discardableResult func enqueueBrushSample(_ ray: BlockRay?, releasing: Bool = false) -> Bool {
        guard !gestureQueue.replaying, gestureQueue.receiving else { return false }
        let index = gestureQueue.gestures.count - 1
        if let ray {
            guard gestureQueue.samples < BrushStrokeSamples.capacity else {
                cancelStroke()
                fail(WorldError.invalid("The brush input queue is full; pending strokes were cancelled. Accepted edits are kept"))
                return true
            }
            gestureQueue.gestures[index].rays.append(ray)
            gestureQueue.samples += 1
        }
        gestureQueue.gestures[index].released = releasing
        return true
    }

    func drainBrushGestures() {
        let queue = gestureQueue
        guard !queue.work.running else { return }
        queue.work.start { [self] ticket in
            while queue.work.accepts(ticket), queue.pending {
                await waitForReleasedStroke()
                await placement.waitForStamping()
                await waitForOperationAndBrushPreview()
                while waitsForIsolatedBrushScene, queue.work.accepts(ticket) {
                    do { try await isolationWork.waitCancellable() } catch {}
                }
                guard queue.work.accepts(ticket), !retired else { return }
                guard queue.context == brushGestureContext, !busy else {
                    queue.cancel()
                    return
                }
                guard preview == nil else { return }
                let gesture = queue.gestures.removeFirst()
                queue.samples -= gesture.rays.count
                if queue.gestures.isEmpty { queue.context = nil }
                queue.replaying = true
                if let first = gesture.rays.first {
                    if gesture.structure {
                        if beginStructureStroke(first) {
                            for ray in gesture.rays.dropFirst() { sampleStructureStroke(ray) }
                            if gesture.released, let last = gesture.rays.last { releaseStructureStroke(last) }
                        }
                    } else {
                        beginStroke(first)
                        for ray in gesture.rays.dropFirst() { sampleStroke(ray) }
                        if gesture.released { releaseStroke() }
                    }
                }
                queue.replaying = false
            }
        }
    }

    package func waitForBrushGestures() async {
        await gestureQueue.work.wait()
        await waitForReleasedStroke()
        await placement.waitForStamping()
        await waitForOperationAndBrushPreview()
    }
}
