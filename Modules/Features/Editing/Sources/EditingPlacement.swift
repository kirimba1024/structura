import DataEditing
import Document
import Formats
import Foundation
import Meshing
import Minecraft
import Voxel
import WorldModel

package struct PasteOptions: Equatable, Sendable {
    package var includeAir = true
    package var copies = 1
    package var step = SIMD3<Int>.zero
    package var filter = ""

    package init(includeAir: Bool = true, copies: Int = 1, step: SIMD3<Int> = .zero, filter: String = "") {
        self.includeAir = includeAir
        self.copies = copies
        self.step = step
        self.filter = filter
    }

    func applying(to original: PlacementPlan) throws -> PlacementPlan {
        guard (1...EditLimits.copies).contains(copies), [step.x, step.y, step.z].allSatisfy(CoordinateLimits.horizontal.contains) else {
            throw WorldError.invalid("Choose 1–\(EditLimits.copies) copies and a step inside the world border")
        }
        var plan = original.repeating(copies, step: step)
        plan.predicate = try selectionBlockPredicate(filter)
        plan.includeAir = includeAir
        _ = try EditProposal.placement(plan).validatedEdits()
        return plan
    }
}

extension EditingSession {
    func installStamp(_ stamp: StampPlacement) {
        placement.beginStamping(stamp)
        brushModel.pointerTool = .paint
        brushModel.brushOperation = .paint
        selectionModel.picking.cancel()
        replacePreview(nil, accepting: nil)
        statusModel.message = structureStampHint
    }

    package var originalPasteUnavailable: String? {
        if retired { return "This document is closed" }
        if clipboard == nil { return "Copy a selection or import a structure first" }
        if clipboardOrigin == nil { return "This clipboard has no known source position" }
        if busy || fileBusy { return "Wait for the current operation to finish" }
        if preview != nil { return "Apply or cancel the current placement first" }
        return nil
    }

    package func pasteAtOriginalPosition() {
        guard let origin = clipboardOrigin else {
            fail(WorldError.invalid(originalPasteUnavailable ?? "The source position is unknown"))
            return
        }
        guard originalPasteUnavailable == nil else { return }
        do { try preparePlacement(stamping: false, followCursor: false, origin: origin) } catch { fail(error) }
    }

    package func updatePasteOptions(_ options: PasteOptions) throws {
        guard !retired, !busy, !fileBusy, !placement.drawingStructureStroke, let clipboard = paintClipboard ?? clipboard else {
            throw WorldError.invalid("Finish the current operation before changing paste options")
        }
        if let proposal = preview {
            guard let original = proposal.placement, original.source == nil else {
                throw WorldError.invalid("Paste options do not change a Move or another pending edit")
            }
            let plan = try options.applying(to: original)
            blockTransform.cancel()
            pasteOptions = options
            replacePreview(.placement(plan), accepting: pendingNBTDraft)
        } else {
            _ = try options.applying(to: PlacementPlan(clipboard: clipboard, origin: (cornerA ?? virtualStructure?.origin ?? .zero) - clipboardAnchor))
            pasteOptions = options
        }
        if let stamp = placement.stamp {
            placement.stamp = StampPlacement(
                clipboard: preview?.placement?.clipboard ?? stamp.clipboard, anchor: stamp.anchor,
                predicate: try selectionBlockPredicate(options.filter), includeAir: options.includeAir, label: stamp.label)
        }
    }

    package func resetPasteOptions() {
        do {
            try updatePasteOptions(PasteOptions())
            setPlacement(blocks: (paintClipboard ?? clipboard)?.isEntityOnly == false, creatures: true)
        } catch { fail(error) }
    }

    package func setPlacementCoordinate(_ axis: BlockAxis, to value: Double) {
        guard value.isFinite, abs(value) <= Double(WorldLimits.horizontal.upperBound) else { return }
        if preview == nil, isStamping, let stamp = placement.stamp {
            do {
                var plan = PlacementPlan(
                    clipboard: stamp.clipboard, origin: (cornerA ?? documentBounds?.lower ?? .zero) - stamp.anchor,
                    blocks: placement.blocks, creatures: placement.creatures, label: stamp.label)
                plan.predicate = stamp.predicate
                plan.includeAir = stamp.includeAir
                let proposal = EditProposal.placement(plan)
                _ = try proposal.validatedEdits()
                placement.freezeStamping()
                placement.freezePlacement()
                placement.pinnedCopy = true
                replacePreview(proposal, accepting: pendingNBTDraft)
            } catch {
                fail(error)
                return
            }
        }
        guard let plan = preview?.placement else { return }
        let changed: Bool
        if plan.clipboard.isEntityOnly {
            var point = plan.position
            point[axis.index] = value
            changed = moveEntityPreview(to: point)
        } else {
            guard value.rounded() == value else { return }
            changed = movePreview(to: plan.origin.replacing(axis, with: Int(value)))
        }
        if changed {
            placement.freezePlacement()
            if presentedPreview?.awaitingSurface == true { updatePreviewGeometry() }
        }
    }

    package func setFollowsCursor(_ follows: Bool) {
        guard !busy, !placement.confirming else { return }
        if !follows, placement.pendingCursor != nil {
            confirmPlacement(immediately: false)
            return
        }
        if follows { placement.followsCursor = true } else { placement.freezePlacement() }
    }

    package func trackPlacement(_ ray: @autoclosure () -> BlockRay?) {
        placement.planeY = brushModel.planeY
        if isStamping, preview == nil {
            placement.trackStamp(ray()) { [self] error in statusModel.message = error.localizedDescription }
            return
        }
        guard let plan = preview?.placement else { return }
        let generation = previewGeneration
        let tracked = placement.track(
            ray(), anchor: placementAnchor, entityOnly: plan.clipboard.isEntityOnly, predicting: placementBody != nil,
            content: plan.contentID, revision: documentRevision
        ) { [self] target in
            cursorPreview = true
            defer { cursorPreview = false }
            if plan.clipboard.isEntityOnly {
                if preview?.placement?.position != target { moveEntityPreview(to: target) }
            } else {
                let point = BlockPosition(x: Int(target.x), y: Int(target.y), z: Int(target.z))
                if preview?.selection.lower != point { movePreview(to: point) }
            }
        } failed: { [self] error in
            placementTargetFailed(error)
        }
        if tracked, placement.pendingCursor != nil, previewGeneration == generation { updatePreviewGeometry() }
    }

    @discardableResult package func moveEntityPreview(to point: SIMD3<Double>) -> Bool {
        guard !busy, let plan = preview?.placement, plan.clipboard.isEntityOnly else { return false }
        do {
            let moved = EditProposal.placement(try plan.movingEntity(to: point))
            _ = try moved.validatedEdits()
            replacePreview(moved, accepting: pendingNBTDraft)
            return true
        } catch {
            fail(error)
            return false
        }
    }

    package func updateEntityPlacement(_ entity: WorldEntity) throws {
        guard !busy, !fileBusy, var plan = preview?.placement, plan.clipboard.isEntityOnly, plan.clipboard.entities?.count == 1 else {
            throw WorldError.invalid("Select one placed entity to adjust its pose")
        }
        plan.origin = try BlockPosition.containing(entity.position)
        plan.clipboard.entities = try EntityTree.translated(
            [entity.data], by: -plan.origin.vector, dataVersion: plan.clipboard.dataVersion, scope: .entity)
        let proposal = EditProposal.placement(plan)
        _ = try proposal.validatedEdits()
        placement.freezePlacement()
        if plan.source == nil { try placement.transformStamp(clipboard: plan.clipboard, anchor: placementAnchor) }
        replacePreview(proposal, accepting: pendingNBTDraft)
        statusModel.message =
            plan.source == nil ? "Copy pinned · Move with XYZ or rotate · Apply to place" : "Move preview · Apply to accept, Cancel to keep the original"
    }

    package func stamp(_ ray: BlockRay, spaced: Bool = false) {
        guard isStamping else { return }
        placement.planeY = brushModel.planeY
        let immediate = brushModel.applyImmediately
        placement.sampleStamp(ray, spaced: spaced) { [self] edit, point in
            do { try acceptStamp(edit, at: point, immediately: immediate) } catch { fail(error) }
            if immediate { await waitForAction() }
        } failed: { [self] error in
            fail(error)
        }
    }

    package func stamp(at point: BlockPosition, spaced: Bool = false) throws {
        guard isStamping else { return }
        guard let edit = try placement.stampEdit(at: point, spaced: spaced) else { return }
        try acceptStamp(edit, at: point.vector, immediately: brushModel.applyImmediately)
    }

    private func acceptStamp(_ edit: RegionEdit, at point: SIMD3<Double>, immediately: Bool) throws {
        guard preview == nil else { return }
        if immediately, submitStampHint(at: point) { return }
        if !immediately {
            placement.freezeStamping()
        }
        submit(.edit(edit, label: placement.stamp?.label ?? "Duplicate"), immediately: immediately)
    }

    package func confirmPlacement(_ ray: BlockRay? = nil, immediately: Bool? = nil) {
        placement.planeY = brushModel.planeY
        guard let plan = preview?.placement else { return }
        let immediate = immediately ?? brushModel.applyImmediately
        placement.confirm(ray, anchor: placementAnchor, entityOnly: plan.clipboard.isEntityOnly, predicting: placementBody != nil) { [weak self] point in
            guard let self else { return false }
            if plan.clipboard.isEntityOnly { return moveEntityPreview(to: point) }
            return movePreview(to: BlockPosition(x: Int(point.x), y: Int(point.y), z: Int(point.z)))
        } accept: { [weak self] in
            self?.acceptPlacement(immediately: immediate)
        } failed: { [weak self] error in
            self?.placementTargetFailed(error)
        }
        if placement.pendingCursor != nil { updatePreviewGeometry() }
    }

    private func acceptPlacement(immediately: Bool) {
        guard preview?.isPlacement == true else { return }
        placement.freezePlacement()
        submitPreview(immediately: immediately)
    }

    private func placementTargetFailed(_ error: Error) {
        statusModel.message = error.localizedDescription
        if presentedPreview?.awaitingSurface == true { describePreview("Unconfirmed placement · " + error.localizedDescription) }
    }
}
