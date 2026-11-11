import Analysis
import Document
import Meshing
import WorldModel

extension EditingSession {
    package var roomVolumeOverlay: VolumeOverlay? { roomProjections?.volumeOverlay }
    package var roomVolumeSection: VolumeSection? { historyInspection == nil ? roomProjections?.section : nil }
    package var roomVolumeContours: Bool { roomProjections?.volumeContours ?? false }
    package var roomVolumeDensity: Double { roomProjections?.volumeDensity ?? VolumeOverlay.defaultDensity }

    package func roomProjectionSession() -> ProjectionSession? {
        guard !retired else { return nil }
        if let roomProjections { return roomProjections }
        let result = ProjectionSession(
            document: document,
            settings: PreviewSettings(shown: false, mode: .sides, layers: [], coloring: .blocks), scope: .structure)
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
