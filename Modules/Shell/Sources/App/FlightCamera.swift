import Foundation
import MapsCore
import Meshing
import Voxel
import WorldModel
import simd

struct CameraPresentation: Equatable {
    let position: SIMD3<Double>
    let yaw: Double
    let pitch: Double
    init(_ camera: FlightCamera) {
        position = camera.position
        yaw = camera.yaw
        pitch = camera.pitch
    }
    var forward: SIMD3<Float> {
        let y = yaw * .pi / 180
        let p = pitch * .pi / 180
        return SIMD3(Float(-sin(y) * cos(p)), Float(-sin(p)), Float(cos(y) * cos(p)))
    }
}

struct FlightCamera {
    static let worldSpeed = 64.0
    var position = SIMD3<Double>(0, 100, 0)
    var yaw = 135.0
    var pitch = 20.0
    var speed = FlightCamera.worldSpeed
    var keys = Set<UInt16>()
    var inputAt: Double?
    var forward: SIMD3<Float> { CameraPresentation(self).forward }

    static func isolateSpeed(for bounds: BlockSelection) -> Double {
        let size = bounds.dimensions
        return min(Self.worldSpeed, max(4, Double(max(size.x, size.y, size.z) / 2)))
    }

    mutating func turn(dx: Double, dy: Double, time: Double) {
        yaw += dx * 0.16
        pitch = min(89, max(-89, pitch + dy * 0.16))
        inputAt = time
    }

    mutating func orbit(around center: SIMD3<Double>, dx: Double, dy: Double, time: Double) {
        guard dx.isFinite, dy.isFinite else { return }
        let offset = position - center
        let distance = max(0.5, simd_length(offset))
        yaw = atan2(offset.x, -offset.z) * 180 / .pi + dx * 0.3
        pitch = min(89, max(-89, asin(min(1, max(-1, offset.y / distance))) * 180 / .pi + dy * 0.3))
        position = center - SIMD3<Double>(forward) * distance
        inputAt = time
    }

    mutating func zoom(around center: SIMD3<Double>, factor: Double, time: Double, preservingDirection: Bool = false) {
        guard factor.isFinite, factor > 0 else { return }
        let offset = position - center
        let currentDistance = simd_length(offset)
        let distance = min(4096, max(0.5, currentDistance * factor))
        if preservingDirection, currentDistance > 0 {
            if distance != currentDistance { position = center + (offset / currentDistance) * distance }
            inputAt = time
            return
        }
        orbit(around: center, dx: 0, dy: 0, time: time)
        position = center - SIMD3<Double>(forward) * distance
    }

    mutating func align(to axis: BlockAxis, positive: Bool = true, toggle: Bool = false, time: Double) {
        var positive = positive
        let component = forward[axis.index]
        if toggle, abs(component) > 0.999999 { positive = component > 0 }
        switch axis {
        case .x:
            yaw = positive ? 90 : 270
            pitch = 0
        case .y: pitch = positive ? 90 : -90
        case .z:
            yaw = positive ? 180 : 0
            pitch = 0
        }
        inputAt = time
    }

    mutating func advance(seconds: Double, time: Double, fast: Bool) -> Bool {
        guard seconds > 0, !keys.isEmpty else { return false }
        let f = SIMD3<Double>(forward)
        let right = simd_normalize(simd_cross(f, SIMD3(0, 1, 0)))
        var movement = SIMD3<Double>.zero
        if keys.contains(ViewportKey.w) || keys.contains(ViewportKey.up) { movement += f }
        if keys.contains(ViewportKey.s) || keys.contains(ViewportKey.down) { movement -= f }
        if keys.contains(ViewportKey.a) || keys.contains(ViewportKey.left) { movement -= right }
        if keys.contains(ViewportKey.d) || keys.contains(ViewportKey.right) { movement += right }
        if keys.contains(ViewportKey.e) || keys.contains(ViewportKey.space) { movement.y += 1 }
        if keys.contains(ViewportKey.q) { movement.y -= 1 }
        guard simd_length_squared(movement) > 0 else { return false }
        position += simd_normalize(movement) * speed * (fast ? 4 : 1) * min(seconds, 0.05)
        inputAt = time
        return true
    }
}
