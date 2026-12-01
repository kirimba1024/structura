import Document
import Meshing
import Voxel
import WorldModel

extension EditingSession {
    package var structureStampHint: String {
        brushModel.applyImmediately
            ? "Drag to paint copies · Release to place · Undo reverses the stroke"
            : "Click to pin a copy · Move with XYZ or rotate · Apply to place"
    }

    package var structureStrokeBounds: [BlockSelection] {
        guard case .stamps(let plan) = preview, placement.drawingStructureStroke || presentedPreview?.render == nil else { return [] }
        return plan.edits.filter { $0.changesBlocks && $0.clipboard?.isEntityOnly != true }.map(\.selection)
    }

    package var presentedStampBounds: BlockSelection? {
        guard let presentation = presentedPreview, presentation.acceptedRevision == nil, presentation.proposal.showsBlockBounds else { return nil }
        let proposal = presentation.proposal
        if case .stamps = proposal { return nil }
        return proposal.extent
    }

    package var entityStrokePreview: EntityStrokePreview? {
        guard case .stamps = preview, placement.drawingStructureStroke || presentedPreview?.render == nil else { return nil }
        return placement.strokePreview
    }

    package var canPaintStructure: Bool {
        brushModel.pointerTool == .paint && placement.isStamping && !fileBusy && !fileSelection.running
            && (defersBrushGesture || !busy && preview == nil && !placement.drawingStructureStroke)
    }

    @discardableResult package func beginStructureStroke(_ ray: BlockRay) -> Bool {
        guard canPaintStructure else { return false }
        if enqueueBrushGesture(ray, structure: true) { return true }
        let preservesHover =
            preview == nil && placement.hint != nil && presentedPreview?.generation == previewGeneration && presentedPreview?.edit != nil
        guard placement.beginStructureStroke(consumingHint: preservesHover) else { return false }
        selectionModel.picking.cancel()
        if !preservesHover { replacePreview(nil, accepting: nil) }
        enqueueStructureStroke(ray)
        return true
    }

    package func sampleStructureStroke(_ ray: BlockRay) {
        if !enqueueBrushSample(ray) { enqueueStructureStroke(ray) }
    }
    package func releaseStructureStroke(_ ray: BlockRay) {
        if !enqueueBrushSample(ray, releasing: true) { enqueueStructureStroke(ray, releasing: true) }
    }

    package func cancelStructureStroke() {
        if !gestureQueue.replaying, gestureQueue.gestures.last?.structure == true { gestureQueue.cancel() }
        guard placement.drawingStructureStroke else { return }
        placement.freezeStamping()
        if preview == nil {
            replacePreview(nil, accepting: nil)
        } else if case .stamps = preview {
            replacePreview(nil, accepting: nil)
        }
    }

    private func enqueueStructureStroke(_ ray: BlockRay, releasing: Bool = false) {
        placement.planeY = buildPlaneY
        placement.sampleStructureStroke(ray, releasing: releasing) { [self] plan, preservesHint in
            if !preservesHint || presentedPreview == nil { replacePreview(.stamps(plan), accepting: previewDataInput) }
            if let markers = placement.strokePreview, structureStrokeBounds.isEmpty {
                statusModel.message =
                    markers.count == markers.totalCount
                    ? "\(markers.totalCount.formatted()) objects · Release to finish the stroke"
                    : "Showing \(markers.count.formatted()) of \(markers.totalCount.formatted()) object markers · Release to finish the stroke"
            } else {
                statusModel.message = "\(plan.edits.count) structures · Release to finish the stroke"
            }
        } missed: { [self] in
            if preview == nil, presentedPreview != nil { replacePreview(nil, accepting: nil) }
        } finished: { [self] stroke in
            if !brushModel.applyImmediately, stroke.edits.count == 1, let edit = stroke.edits.first {
                let stamp = stroke.stamp
                let plan = PlacementPlan(
                    content: stamp.isEntityOnly ? edit.clipboard.map(PlacementContent.init) ?? stamp.content : stamp.content,
                    origin: edit.selection.lower, predicate: stamp.predicate, includeAir: stamp.includeAir,
                    blocks: stroke.blocks, creatures: stroke.creatures, label: stamp.label)
                placement.freezePlacement()
                placement.pinnedCopy = true
                replacePreview(.placement(plan), accepting: previewDataInput)
                statusModel.message = "Copy pinned · Move with XYZ or rotate · Apply to place"
            } else if !stroke.edits.isEmpty {
                let preservesBody = presentedPreview?.render != nil
                if preview == nil {
                    do { replacePreview(.stamps(try StampStrokePlan(stroke.edits)), accepting: previewDataInput) } catch {
                        fail(error)
                        return
                    }
                } else {
                    updatePreviewGeometry()
                }
                if brushModel.applyImmediately {
                    if preservesBody {
                        applyBrushPreviewWhenReady()
                    } else {
                        submitPreview(immediately: true)
                    }
                } else {
                    statusModel.message = "Paint structures · Apply to accept, Cancel to keep the original"
                }
            } else {
                if presentedPreview != nil { replacePreview(nil, accepting: nil) }
                statusModel.message = "Point at a surface to paint structures"
            }
        } failed: { [self] error in
            gestureQueue.cancel()
            replacePreview(nil, accepting: nil)
            fail(error)
        }
    }
}
