import DataEditing
import Foundation
import WorldModel

extension EditingSession {
    package func waitForDataChange() async {
        await fileSelection.wait()
        await operations.waitForDataChange()
    }

    package func acceptObjectData(entities: Bool) async throws {
        guard !retired, !busy, !fileBusy, preview == nil else { throw WorldError.invalid("Finish the current edit first") }
        let target: NBTEditInput.Target
        if entities {
            guard let request = entityDataRequest else { throw WorldError.invalid("Select the object to edit") }
            target = .entities(request)
        } else {
            guard let point = cornerA else { throw WorldError.invalid("Select the block to edit") }
            target = .block(point)
        }
        guard let draft = objectModel.dataInput.current(target) else { throw WorldError.invalid("Wait for the object's data to load") }
        let dirty = draft.isDirty
        let revision = documentRevision
        if entities { proposeEntities(immediately: true) } else { proposeNBT(immediately: true) }
        await operations.waitForDataChange()
        try Task.checkCancellation()
        guard !retired else { throw CancellationError() }
        guard objectModel.dataInput.current(target)?.isDirty != true, !dirty || documentRevision != revision else {
            throw WorldError.invalid(entities ? statusModel.fileMessage : statusModel.message)
        }
    }
}
