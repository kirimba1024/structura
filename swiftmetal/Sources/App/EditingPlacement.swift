import Foundation

extension EditingSession {
    func freezePlacement() { placement.freezePlacement() }
    func freezeStamping() { placement.freezeStamping() }
    func stopStamping() { placement.stopStamping() }
    func waitForStamping() async { await placement.waitForStamping() }

    func trackPlacement(_ ray: BlockRay) {
        guard preview?.isPlacement == true else { return }
        placement.track(ray,anchor: clipboardAnchor) { [self] target in
            if preview?.selection.lower != target { movePreview(to: target) }
        } failed: { [self] error in message = error.localizedDescription }
    }

    func stamp(_ ray: BlockRay,spaced: Bool = false) {
        placement.sampleStamp(ray,spaced: spaced) { [self] edit in
            perform { document,id in try await document.edit([edit],label: "Stamp",id: id) }
            await waitForAction()
        } failed: { [self] error in fail(error) }
    }

    func stamp(at point: BlockPosition,spaced: Bool = false) throws {
        guard let edit = try placement.stampEdit(at: point,spaced: spaced) else { return }
        perform { document,id in try await document.edit([edit],label: "Stamp",id: id) }
    }
}
