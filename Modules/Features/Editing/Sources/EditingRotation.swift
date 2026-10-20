import Voxel
import WorldModel
import Foundation

extension EditingSession {
    package func updateRotationAxes() {
        rotationWork.cancel()
        rotationAxes = []
        let clipboard = preview?.placement?.clipboard
        guard !retired,!isStamping,selectedEntity == nil || clipboard?.isEntityOnly == false,virtualStructure == nil || clipboard != nil,
              preview == nil || preview?.isPlacement == true else { return }
        let request = selectionRequest
        guard clipboard != nil || request != nil else { return }
        let document = document,allowed = allowedStates
        rotationWork.start { [self] ticket in
            do {
                let revision = await document.snapshot().revision
                let value: BlockClipboard
                if let clipboard { value = clipboard }
                else if let request {
                    let captured = try await document.readSelection(request)
                    guard captured.revision == revision else { return }
                    value = captured.value
                } else { return }
                let axes = try await previewPool.runCancellable { check in
                    try value.supportedRotationAxes(allowed: allowed,check: check)
                }
                let current = await document.snapshot().revision
                guard rotationWork.accepts(ticket),current == revision,!retired else { return }
                rotationAxes = axes
            } catch is CancellationError {}
            catch {
                if rotationWork.accepts(ticket) { statusModel.message = "Rotation unavailable: "+error.localizedDescription }
            }
        }
    }
}
