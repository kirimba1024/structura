import Foundation
import MapsCore
import Meshing
import Voxel

extension DocumentSession {
    func teleportMapEntity(_ marker: MapEntity) {
        let point = marker.entity?.position ?? marker.position.vector
        moveCameraFromMap(to: point + SIMD3(0, 0.8, 0) - SIMD3<Double>(camera.forward) * 3)
    }
}
