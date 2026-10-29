import Foundation

package struct JigsawGraphCamera: Equatable, Sendable {
    package var yaw: Double = -0.6
    package var pitch: Double = 0.55
    package var zoom: Double = 1
    package var center: SIMD3<Double>?
    package var radius: Double?
    package init() {}

    package func project(_ point: SIMD3<Double>) -> SIMD3<Double> {
        let x = point.x * cos(yaw) - point.z * sin(yaw)
        let z = point.x * sin(yaw) + point.z * cos(yaw)
        return SIMD3(x, point.y * cos(pitch) - z * sin(pitch), point.y * sin(pitch) + z * cos(pitch))
    }

    package mutating func orbit(_ delta: SIMD2<Double>) {
        yaw += delta.x * 0.008
        pitch = min(1.35, max(-0.15, pitch + delta.y * 0.008))
    }

    package mutating func magnify(_ factor: Double) { zoom = min(8, max(0.25, zoom * factor)) }

    package func displacement(_ delta: SIMD2<Double>, scale: Double) -> SIMD3<Double> {
        let x = delta.x / max(0.001, scale)
        let y = -delta.y / max(0.001, scale)
        return SIMD3(x * cos(yaw) - y * sin(pitch) * sin(yaw), y * cos(pitch), -x * sin(yaw) - y * sin(pitch) * cos(yaw))
    }
}
