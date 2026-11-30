import Analysis
import Document
import Foundation
import Meshing
import WorldModel

extension EditingSession {
    package var roomVolumeOverlay: VolumeOverlay? { roomProjections?.volumeOverlay }

    package func roomProjectionSession() -> ProjectionSession? {
        guard !retired else { return nil }
        if let roomProjections { return roomProjections }
        let capture: (@Sendable (SelectionRequest) async throws -> CapturedSelection)?
        if let structure {
            let document = document
            let files = files
            capture = { request in
                let snapshot = await document.snapshot()
                let value = try await files.run { try structure.capture(snapshot) }
                try Task.checkCancellation()
                guard await document.revision == snapshot.revision else { throw CancellationError() }
                return CapturedSelection(
                    revision: snapshot.revision, value: value, dependencies: snapshot.dependencies(in: request.dependencyBounds))
            }
        } else {
            capture = nil
        }
        let result = ProjectionSession(
            document: document,
            settings: PreviewSettings(shown: false, mode: .sides, layers: [], coloring: .blocks), scope: .structure, capture: capture)
        result.mode = .sides
        result.preservesEntityPose = true
        result.materials = exportMaterials
        roomProjections = result
        refreshRoomProjections()
        return result
    }

    func refreshRoomProjections() {
        guard let roomProjections else { return }
        roomProjections.update(documentBounds.map { SelectionRequest(selection: $0) }, preservingModel: true)
        roomProjections.documentChanged(currentView)
    }
}
