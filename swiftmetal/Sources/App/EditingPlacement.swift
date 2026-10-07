import Foundation

extension EditingSession {
    func trackPlacement(_ ray: BlockRay) {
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

    func moveEntityPreview(to point: SIMD3<Double>) {
        guard !busy,let plan = preview?.placement,plan.clipboard.isEntityOnly else { return }
        do {
            let moved = EditProposal.placement(try plan.movingEntity(to: point))
            _ = try moved.validatedEdits()
            preview = moved
        } catch { fail(error) }
    }

    func stamp(_ ray: BlockRay,spaced: Bool = false) {
        placement.sampleStamp(ray,spaced: spaced) { [self] edit in
            do { try acceptStamp(edit) } catch { fail(error) }
            if brushModel.applyImmediately { await waitForAction() }
        } failed: { [self] error in fail(error) }
    }

    func stamp(at point: BlockPosition,spaced: Bool = false) throws {
        guard let edit = try placement.stampEdit(at: point,spaced: spaced) else { return }
        try acceptStamp(edit)
    }

    private func acceptStamp(_ edit: RegionEdit) throws {
        guard preview == nil else { return }
        if !brushModel.applyImmediately {
            placement.freezeStamping()
        }
        submit(.edit(edit,label: "Duplicate"),immediately: brushModel.applyImmediately)
    }

    func confirmPlacement(_ ray: BlockRay? = nil) {
        placement.confirm(ray,track: trackPlacement) { [weak self] in self?.acceptPlacement() }
    }

    private func acceptPlacement() {
        guard let preview,preview.isPlacement else { return }
        placement.freezePlacement()
        submit(preview,immediately: brushModel.applyImmediately)
    }
}
