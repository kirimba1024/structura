import Foundation

extension EditingSession {
    func trackPlacement(_ ray: BlockRay) {
        guard preview?.isPlacement == true else { return }
        placement.track(ray,anchor: clipboardAnchor) { [self] target in
            if preview?.selection.lower != target { movePreview(to: target) }
        } failed: { [self] error in statusModel.message = error.localizedDescription }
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
        submit(.edit(edit,label: "Stamp"),immediately: brushModel.applyImmediately)
    }

    func confirmPlacement() {
        guard let preview,preview.isPlacement else { return }
        placement.freezePlacement()
        submit(preview,immediately: brushModel.applyImmediately)
    }
}
