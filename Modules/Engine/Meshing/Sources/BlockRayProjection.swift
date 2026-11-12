import Foundation
import Minecraft
import Voxel
import WorldModel
import simd

extension BlockRay {
    package func projectedHit(on surface: Hit) -> Hit? {
        guard CoordinateLimits.contains(surface.position),
            let axis = (0..<3).first(where: { surface.normal[$0] != 0 }),
            surface.normal[axis] == 1 || surface.normal[axis] == -1,
            (0..<3).allSatisfy({ $0 == axis || surface.normal[$0] == 0 }),
            (0..<3).allSatisfy({ origin[$0].isFinite && direction[$0].isFinite }),
            abs(origin.x) < WorldLimits.serializedMagnitudeExclusive, abs(origin.z) < WorldLimits.serializedMagnitudeExclusive, abs(origin.y) < 2048,
            maximumDistance.isFinite, maximumDistance > 0, maximumDistance <= 4096
        else { return nil }
        let length = simd_length(direction)
        guard length.isFinite, length > 0, abs(direction[axis]) / length > 1e-6 else { return nil }
        let plane = surface.position.vector[axis] + (surface.normal[axis] > 0 ? 1 : 0)
        let distance = (plane - origin[axis]) / direction[axis]
        guard distance.isFinite, distance >= 0, distance * length <= maximumDistance else { return nil }
        let point = origin + direction * distance - SIMD3<Double>(surface.normal) * 1e-7
        guard let cell = BlockPosition.containingIfValid(point), CoordinateLimits.contains(cell), CoordinateLimits.contains(cell + surface.normal),
            bounds.map({ $0.contains(cell) || $0.contains(cell + surface.normal) }) ?? true,
            visible?(cell) ?? true
        else { return nil }
        return Hit(position: cell, normal: surface.normal)
    }
}
