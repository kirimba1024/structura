import DataEditing
import DataUI
import Document
import Voxel
import Meshing
import Minecraft
import WorldModel
import Foundation

extension EditingSession {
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
        if changed { placement.freezePlacement() }
    }

    package func trackPlacement(_ ray: BlockRay) {
        placement.planeY = brushModel.planeY
        if isStamping,preview == nil {
            placement.trackStamp(ray) { [self] error in statusModel.message = error.localizedDescription }
            return
        }
        guard let plan = preview?.placement else { return }
        placement.track(ray,anchor: clipboardAnchor,entityOnly: plan.clipboard.isEntityOnly) { [self] target in
            if plan.clipboard.isEntityOnly {
                if preview?.placement?.position != target { moveEntityPreview(to: target) }
            } else {
                let point = BlockPosition(x: Int(target.x),y: Int(target.y),z: Int(target.z))
                if preview?.selection.lower != point { movePreview(to: point) }
            }
        } failed: { [self] error in statusModel.message = error.localizedDescription }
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
        placement.sampleStamp(ray,spaced: spaced) { [self] edit in
            do { try acceptStamp(edit,immediately: immediate) } catch { fail(error) }
            if immediate { await waitForAction() }
        } failed: { [self] error in fail(error) }
    }

    package func stamp(at point: BlockPosition,spaced: Bool = false) throws {
        guard let edit = try placement.stampEdit(at: point,spaced: spaced) else { return }
        try acceptStamp(edit,immediately: brushModel.applyImmediately)
    }

    private func acceptStamp(_ edit: RegionEdit,immediately: Bool) throws {
        guard preview == nil else { return }
        if !immediately {
            placement.freezeStamping()
        }
        submit(.edit(edit,label: "Duplicate"),immediately: immediately)
    }

    package func confirmPlacement(_ ray: BlockRay? = nil) {
        placement.planeY = brushModel.planeY
        guard let plan = preview?.placement else { return }
        let immediate = brushModel.applyImmediately
        placement.confirm(ray,anchor: clipboardAnchor,entityOnly: plan.clipboard.isEntityOnly) { [weak self] point in
            guard let self else { return false }
            if plan.clipboard.isEntityOnly { return moveEntityPreview(to: point) }
            return movePreview(to: BlockPosition(x: Int(point.x),y: Int(point.y),z: Int(point.z)))
        } accept: { [weak self] in self?.acceptPlacement(immediately: immediate) }
        failed: { [weak self] error in self?.statusModel.message = error.localizedDescription }
    }

    private func acceptPlacement(immediately: Bool) {
        guard preview?.isPlacement == true else { return }
        placement.freezePlacement()
        submitPreview(immediately: immediately)
    }
}
