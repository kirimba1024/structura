import Foundation

struct EntityPose: Equatable, Sendable {
    var position: SIMD3<Double>
    var yaw: Double
    var pitch: Double

    init(_ entity: WorldEntity) {
        position = entity.position
        yaw = entity.data["Rotation"]?.items.first?.number ?? Double(entity.yaw)
        pitch = entity.data["Rotation"]?.items.dropFirst().first?.number ?? 0
    }

    func validated() throws -> Self {
        guard (0..<3).allSatisfy({ position[$0].isFinite }),abs(position.x) <= 30_000_000,
              abs(position.z) <= 30_000_000,position.y >= -2048,position.y < 2048,yaw.isFinite,pitch.isFinite else {
            throw WorldError.invalid("Entity position or rotation exceeds the supported range")
        }
        var result = self
        result.yaw = (yaw+180).truncatingRemainder(dividingBy: 360)
        if result.yaw < 0 { result.yaw += 360 }
        result.yaw -= 180
        result.pitch = max(-90,min(90,pitch))
        return result
    }
}
