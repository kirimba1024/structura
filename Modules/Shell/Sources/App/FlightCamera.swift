import Voxel
import Meshing
import MapsCore
import WorldModel
import Foundation
import simd

struct CameraPresentation: Equatable {
    let position: SIMD3<Double>
    let yaw: Double
    let pitch: Double
    init(_ camera: FlightCamera) { position = camera.position; yaw = camera.yaw; pitch = camera.pitch }
    var forward: SIMD3<Float> {
        let y = yaw * .pi/180, p = pitch * .pi/180
        return SIMD3(Float(-sin(y)*cos(p)),Float(-sin(p)),Float(cos(y)*cos(p)))
    }
}

struct FlightCamera {
    var position = SIMD3<Double>(0,100,0)
    var yaw = 135.0
    var pitch = 20.0
    var speed = 64.0
    var keys = Set<UInt16>()
    var inputAt: Double?
    var forward: SIMD3<Float> { CameraPresentation(self).forward }

    mutating func turn(dx: Double, dy: Double, time: Double) {
        yaw += dx*0.16; pitch = min(89,max(-89,pitch+dy*0.16)); inputAt = time
    }

    mutating func align(to axis: BlockAxis,positive: Bool = true,time: Double) {
        switch axis {
        case .x: yaw = positive ? 90 : 270; pitch = 0
        case .y: pitch = positive ? 90 : -90
        case .z: yaw = positive ? 180 : 0; pitch = 0
        }
        inputAt = time
    }

    mutating func advance(seconds: Double, time: Double, fast: Bool) -> Bool {
        guard seconds > 0, !keys.isEmpty else { return false }
        let f = SIMD3<Double>(forward), right = simd_normalize(simd_cross(f,SIMD3(0,1,0)))
        var movement = SIMD3<Double>.zero
        if keys.contains(ViewportKey.w) || keys.contains(ViewportKey.up) { movement += f }
        if keys.contains(ViewportKey.s) || keys.contains(ViewportKey.down) { movement -= f }
        if keys.contains(ViewportKey.a) || keys.contains(ViewportKey.left) { movement -= right }
        if keys.contains(ViewportKey.d) || keys.contains(ViewportKey.right) { movement += right }
        if keys.contains(ViewportKey.e) || keys.contains(ViewportKey.space) { movement.y += 1 }
        if keys.contains(ViewportKey.q) { movement.y -= 1 }
        guard simd_length_squared(movement) > 0 else { return false }
        position += simd_normalize(movement)*speed*(fast ? 4 : 1)*min(seconds,0.05)
        inputAt = time; return true
    }
}
