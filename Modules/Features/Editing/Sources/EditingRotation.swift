import Foundation
import Voxel
import WorldModel

extension EditingSession {
    package func updateRotationAxes() {
        rotationWork.cancel()
        let placement = preview?.placement
        let clipboard = placement?.clipboard
        guard !retired, !isStamping, selectedEntity == nil || clipboard != nil, virtualStructure == nil || clipboard != nil,
            preview == nil || preview?.isPlacement == true
        else {
            rotationAxes = []
            rotationTarget = nil
            rotationRevision = nil
            return
        }
        let request = selectionRequest
        guard clipboard != nil || request != nil else {
            rotationAxes = []
            rotationTarget = nil
            rotationRevision = nil
            return
        }
        if rotationTarget != request || rotationRevision != documentRevision { rotationAxes = [] }
        rotationTarget = request
        rotationRevision = documentRevision
        let document = document
        let allowed = allowedStates
        rotationWork.start { [self] ticket in
            do {
                let revision = await document.snapshot().revision
                let value: BlockClipboard
                if let clipboard {
                    value = clipboard
                } else if let request {
                    let captured = try await document.readSelection(request, retainingSource: false)
                    guard captured.revision == revision else { return }
                    value = captured.value
                } else {
                    return
                }
                let axes = try await previewPool.runCancellable { check in
                    try value.supportedRotationAxes(
                        allowed: allowed, allowLoss: true, blocks: placement?.blocks ?? true, creatures: placement?.creatures ?? true, check: check)
                }
                let current = await document.snapshot().revision
                guard rotationWork.accepts(ticket), current == revision, !retired else { return }
                rotationAxes = axes
            } catch is CancellationError {} catch {
                if rotationWork.accepts(ticket) {
                    rotationAxes = []
                    if !busy, statusModel.actionError == nil {
                        statusModel.message = "Rotation unavailable: " + error.localizedDescription
                    }
                }
            }
        }
    }
}
