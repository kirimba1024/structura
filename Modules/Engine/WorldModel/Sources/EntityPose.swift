import Foundation

package struct EntityPose: Equatable, Sendable {
    package var position: SIMD3<Double>
    package var yaw: Double
    package var pitch: Double

    package init(_ entity: WorldEntity) {
        position = entity.position
        let attachment = try? EntityAttachment.read(entity.data, identifier: entity.id)
        yaw = attachment?.angles.x ?? entity.data["Rotation"]?.items.first?.number ?? Double(entity.yaw)
        pitch = attachment?.angles.y ?? entity.data["Rotation"]?.items.dropFirst().first?.number ?? 0
    }

    package func validated() throws -> Self {
        guard CoordinateLimits.contains(position), yaw.isFinite, pitch.isFinite else {
            throw WorldError.invalid("Entity position or rotation exceeds the supported range")
        }
        var result = self
        result.yaw = (yaw + 180).truncatingRemainder(dividingBy: 360)
        if result.yaw < 0 { result.yaw += 360 }
        result.yaw -= 180
        result.pitch = max(-90, min(90, pitch))
        return result
    }

    package func snappingPosition(along axis: BlockAxis? = nil) -> Self {
        var result = self
        if axis == nil || axis == .x { result.position.x = floor(position.x) + 0.5 }
        if axis == nil || axis == .z { result.position.z = floor(position.z) + 0.5 }
        return result
    }
}
