import Foundation
import MapsCore
import Meshing
import Voxel

extension DocumentSession {
    func teleportMapEntity(_ marker: MapEntity) {
        guard canNavigateWorkspace else { return }
        let point = marker.entity?.position ?? marker.position.vector
        releaseInput()
        moveCamera(to: point + SIMD3(0, 0.8, 0) - SIMD3<Double>(camera.forward) * 3)
    }
}
