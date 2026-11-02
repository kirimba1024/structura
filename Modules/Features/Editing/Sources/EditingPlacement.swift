import DataEditing
import Document
import Voxel
import Meshing
import Minecraft
import WorldModel
import Foundation

package struct PasteOptions: Equatable,Sendable {
    package var includeAir = true
    package var copies = 1
    package var step = SIMD3<Int>.zero
    package var filter = ""
    package var keepPlacing = false

    package init(includeAir: Bool = true,copies: Int = 1,step: SIMD3<Int> = .zero,filter: String = "",keepPlacing: Bool = false) {
        self.includeAir = includeAir; self.copies = copies; self.step = step; self.filter = filter; self.keepPlacing = keepPlacing
    }

    package var summary: String {
        var parts = [copies == 1 ? "1 copy" : "\(copies) copies",includeAir ? "Include air" : "Ignore air"]
        if copies > 1 { parts.append("Step \(step.x), \(step.y), \(step.z)") }
        parts.append(filter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "No filter" : "Filter: "+filter)
        if keepPlacing { parts.append("Keep placing") }
        return parts.joined(separator: " · ")
    }

    func applying(to original: PlacementPlan) throws -> PlacementPlan {
        guard (1...EditLimits.copies).contains(copies),[step.x,step.y,step.z].allSatisfy(CoordinateLimits.horizontal.contains) else {
            throw WorldError.invalid("Choose 1–\(EditLimits.copies) copies and a step inside the world border")
        }
        var plan = original.repeating(copies,step: step)
        plan.predicate = try BlockExpression.predicate(filter)
        plan.includeAir = includeAir
        _ = try EditProposal.placement(plan).validatedEdits()
        return plan
    }
}

extension EditingSession {
    package var originalPasteUnavailable: String? {
        if retired { return "This document is closed" }
        if clipboard == nil { return "Copy a selection or import a structure first" }
        if clipboardOrigin == nil { return "This clipboard has no known source position" }
        if busy || fileBusy { return "Wait for the current operation to finish" }
        if preview != nil || isStamping { return "Apply or cancel the current placement first" }
        return nil
    }

    package func pasteAtOriginalPosition() {
        guard let origin = clipboardOrigin else { fail(WorldError.invalid(originalPasteUnavailable ?? "The source position is unknown")); return }
        guard originalPasteUnavailable == nil else { return }
        do { try preparePlacement(stamping: false,followCursor: false,origin: origin) }
        catch { fail(error) }
    }

    package func updatePasteOptions(_ options: PasteOptions) throws {
        guard !retired,!busy,!fileBusy,!isStamping,let clipboard else { throw WorldError.invalid("Finish the current operation before changing paste options") }
        if let proposal = preview {
            guard let original = proposal.placement,original.source == nil else { throw WorldError.invalid("Paste options do not change a Move or another pending edit") }
            let plan = try options.applying(to: original)
            blockTransform.cancel()
            pasteOptions = options
            preview = .placement(plan)
        } else {
            _ = try options.applying(to: PlacementPlan(clipboard: clipboard,origin: (cornerA ?? virtualStructure?.origin ?? .zero)-clipboardAnchor))
            pasteOptions = options
        }
    }

    package func resetPasteOptions() {
        do {
            try updatePasteOptions(PasteOptions())
            setPlacement(blocks: clipboard?.isEntityOnly == false,creatures: true)
        } catch { fail(error) }
    }

    package func setPlacementCoordinate(_ axis: BlockAxis,to value: Double) {
        guard let plan = preview?.placement,value.isFinite,abs(value) <= Double(WorldLimits.horizontal.upperBound) else { return }
        let changed: Bool
        if plan.clipboard.isEntityOnly {
            var point = plan.position; point[axis.index] = value
            changed = moveEntityPreview(to: point)
        } else {
            guard value.rounded() == value else { return }
            changed = movePreview(to: plan.origin.replacing(axis,with: Int(value)))
        }
        if changed {
            placement.freezePlacement()
            if presentedPreview?.awaitingSurface == true { updatePreviewGeometry() }
        }
    }

    package func setFollowsCursor(_ follows: Bool) {
        guard !busy,!placement.confirming else { return }
        if !follows,placement.pendingCursor != nil { confirmPlacement(immediately: false); return }
        if follows { placement.followsCursor = true }
        else { placement.freezePlacement() }
    }

    package func trackPlacement(_ ray: @autoclosure () -> BlockRay?) {
        placement.planeY = brushModel.planeY
        if isStamping,preview == nil {
            placement.trackStamp(ray()) { [self] error in statusModel.message = error.localizedDescription }
            return
        }
        guard let plan = preview?.placement else { return }
        let generation = previewGeneration
        let tracked = placement.track(ray(),anchor: clipboardAnchor,entityOnly: plan.clipboard.isEntityOnly,predicting: placementBody != nil,
                        content: plan.contentID,revision: documentRevision) { [self] target in
            if plan.clipboard.isEntityOnly {
                if preview?.placement?.position != target { moveEntityPreview(to: target) }
            } else {
                let point = BlockPosition(x: Int(target.x),y: Int(target.y),z: Int(target.z))
                if preview?.selection.lower != point { movePreview(to: point) }
            }
        } failed: { [self] error in placementTargetFailed(error) }
        if tracked,placement.pendingCursor != nil,previewGeneration == generation { updatePreviewGeometry() }
    }

    @discardableResult  package func moveEntityPreview(to point: SIMD3<Double>) -> Bool {
        guard !busy,let plan = preview?.placement,plan.clipboard.isEntityOnly else { return false }
        do {
            let moved = EditProposal.placement(try plan.movingEntity(to: point))
            _ = try moved.validatedEdits()
            preview = moved
            return true
        } catch { fail(error); return false }
    }

    package func stamp(_ ray: BlockRay,spaced: Bool = false) {
        placement.planeY = brushModel.planeY
        let immediate = brushModel.applyImmediately
        placement.sampleStamp(ray,spaced: spaced) { [self] edit,point in
            do { try acceptStamp(edit,at: point,immediately: immediate) } catch { fail(error) }
            if immediate { await waitForAction() }
        } failed: { [self] error in fail(error) }
    }

    package func stamp(at point: BlockPosition,spaced: Bool = false) throws {
        guard let edit = try placement.stampEdit(at: point,spaced: spaced) else { return }
        try acceptStamp(edit,at: point.vector,immediately: brushModel.applyImmediately)
    }

    private func acceptStamp(_ edit: RegionEdit,at point: SIMD3<Double>,immediately: Bool) throws {
        guard preview == nil else { return }
        if immediately,submitStampHint(at: point) { return }
        if !immediately {
            placement.freezeStamping()
        }
        submit(.edit(edit,label: placement.stamp?.label ?? "Duplicate"),immediately: immediately)
    }

    package func confirmPlacement(_ ray: BlockRay? = nil,immediately: Bool? = nil) {
        placement.planeY = brushModel.planeY
        guard let plan = preview?.placement else { return }
        let immediate = immediately ?? brushModel.applyImmediately
        placement.confirm(ray,anchor: clipboardAnchor,entityOnly: plan.clipboard.isEntityOnly,predicting: placementBody != nil) { [weak self] point in
            guard let self else { return false }
            if plan.clipboard.isEntityOnly { return moveEntityPreview(to: point) }
            return movePreview(to: BlockPosition(x: Int(point.x),y: Int(point.y),z: Int(point.z)))
        } accept: { [weak self] in self?.acceptPlacement(immediately: immediate) }
        failed: { [weak self] error in self?.placementTargetFailed(error) }
        if placement.pendingCursor != nil { updatePreviewGeometry() }
    }

    private func acceptPlacement(immediately: Bool) {
        guard preview?.isPlacement == true else { return }
        placement.freezePlacement()
        submitPreview(immediately: immediately)
    }

    private func placementTargetFailed(_ error: Error) {
        statusModel.message = error.localizedDescription
        if presentedPreview?.awaitingSurface == true { previewDetail = "Unconfirmed placement · "+error.localizedDescription }
    }
}
