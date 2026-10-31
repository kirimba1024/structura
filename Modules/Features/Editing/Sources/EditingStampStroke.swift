import Document
import Meshing
import Voxel
import WorldModel

extension EditingSession {
    package var structureStampHint: String {
        brushModel.applyImmediately ? "Drag to paint copies · Release to place · Undo reverses the stroke" : "Drag to preview copies · Apply or Cancel"
    }

    package var canPaintStructure: Bool {
        guard !busy, !fileBusy else { return false }
        if isStamping { return preview == nil && !placement.drawingStructureStroke }
        return keepPlacing && placement.followsCursor && preview?.placement?.source == nil && preview?.placement?.repeatCount == 1
    }

    @discardableResult package func beginStructureStroke(_ ray: BlockRay) -> Bool {
        guard canPaintStructure else { return false }
        if let plan = preview?.placement {
            _ = placement.setContents(blocks: plan.blocks, creatures: plan.creatures)
            placement.beginStamping(StampPlacement(clipboard: plan.clipboard, anchor: clipboardAnchor, predicate: plan.predicate, includeAir: plan.includeAir))
            keepPlacing = false
        }
        guard placement.beginStructureStroke() else { return false }
        selectionModel.picking.cancel()
        preview = nil
        enqueueStructureStroke(ray, first: true)
        return true
    }

    package func sampleStructureStroke(_ ray: BlockRay) { enqueueStructureStroke(ray) }
    package func releaseStructureStroke(_ ray: BlockRay) { enqueueStructureStroke(ray, releasing: true) }

    package func cancelStructureStroke() {
        guard placement.drawingStructureStroke else { return }
        placement.freezeStamping()
        if case .stamps = preview { preview = nil }
    }

    private func enqueueStructureStroke(_ ray: BlockRay, first: Bool = false, releasing: Bool = false) {
        placement.planeY = buildPlaneY
        placement.sampleStructureStroke(ray, first: first, releasing: releasing) { [self] plan in
            preview = .stamps(plan)
            statusModel.message = "\(plan.edits.count) structures · Release to finish the stroke"
        } finished: { [self] hasEdits in
            if hasEdits { submitPreview(immediately: brushModel.applyImmediately) } else { statusModel.message = "Point at a surface to paint structures" }
        } failed: { [self] error in
            preview = nil
            fail(error)
        }
    }
}
